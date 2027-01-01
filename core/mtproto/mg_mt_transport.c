#include "mg_mt_transport.h"
#include "mg_crypto.h"
#include "mg_endian.h"
#include "mg_random.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>

struct mg_mt_transport {
    int fd;
    int obfuscated;
    int sent_header;
    mg_aes_ctr *enc;
    mg_aes_ctr *dec;
};

mg_mt_transport *mg_mt_transport_new(void) {
    mg_mt_transport *t = (mg_mt_transport *)calloc(1, sizeof(*t));
    if (t) t->fd = -1;
    return t;
}

void mg_mt_transport_close(mg_mt_transport *t) {
    if (!t) return;
    if (t->fd >= 0) {
        close(t->fd);
        t->fd = -1;
    }
    if (t->enc) { mg_aes_ctr_free(t->enc); t->enc = NULL; }
    if (t->dec) { mg_aes_ctr_free(t->dec); t->dec = NULL; }
    t->sent_header = 0;
    t->obfuscated = 0;
}

void mg_mt_transport_free(mg_mt_transport *t) {
    if (!t) return;
    mg_mt_transport_close(t);
    free(t);
}

int mg_mt_transport_is_connected(const mg_mt_transport *t) {
    return t && t->fd >= 0;
}

int mg_mt_transport_has_data(mg_mt_transport *t, int timeout_ms) {
    struct pollfd pfd;
    int rc;
    if (!t || t->fd < 0) return -1;
    pfd.fd = t->fd;
    pfd.events = POLLIN;
    pfd.revents = 0;
    rc = poll(&pfd, 1, timeout_ms);
    if (rc < 0) return (errno == EINTR) ? 0 : -1;
    if (rc == 0) return 0;
    if (pfd.revents & (POLLERR | POLLHUP | POLLNVAL)) return -1;
    return (pfd.revents & POLLIN) ? 1 : 0;
}

static mg_status write_all(int fd, const uint8_t *buf, size_t len, int timeout_ms) {
    size_t sent = 0;
    while (sent < len) {
        struct pollfd pfd;
        int rc;
        ssize_t n;
        pfd.fd = fd;
        pfd.events = POLLOUT;
        pfd.revents = 0;
        rc = poll(&pfd, 1, timeout_ms);
        if (rc < 0) {
            if (errno == EINTR) continue;
            return MG_E_NET;
        }
        if (rc == 0) return MG_E_TIMEOUT;
        n = send(fd, buf + sent, len - sent, 0);
        if (n < 0) {
            if (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK) continue;
            return MG_E_NET;
        }
        if (n == 0) return MG_E_NET;
        sent += (size_t)n;
    }
    return MG_OK;
}

static mg_status read_all(int fd, uint8_t *buf, size_t len, int timeout_ms) {
    size_t got = 0;
    while (got < len) {
        struct pollfd pfd;
        int rc;
        ssize_t n;
        pfd.fd = fd;
        pfd.events = POLLIN;
        pfd.revents = 0;
        rc = poll(&pfd, 1, timeout_ms);
        if (rc < 0) {
            if (errno == EINTR) continue;
            return MG_E_NET;
        }
        if (rc == 0) return MG_E_TIMEOUT;
        n = recv(fd, buf + got, len - got, 0);
        if (n < 0) {
            if (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK) continue;
            return MG_E_NET;
        }
        if (n == 0) return MG_E_NET;
        got += (size_t)n;
    }
    return MG_OK;
}

static int bad_obfs_prefix(const uint8_t init[64]) {
    uint32_t first = mg_get_u32le(init);
    uint32_t second = mg_get_u32le(init + 4);
    if (init[0] == 0xefu) return 1;
    if (first == 0x44414548u || first == 0x54534f50u || first == 0x20544547u ||
        first == 0x2054504fu || first == 0xeeeeeeeeu || first == 0xddddddddu ||
        first == 0x02010316u) return 1;
    if (second == 0x00000000u) return 1;
    return 0;
}

mg_status mg_mt_transport_connect(mg_mt_transport *t, const char *host, uint16_t port,
                                  int16_t dc_id, int obfuscated, int timeout_ms) {
    struct addrinfo hints, *res = NULL, *rp;
    char port_str[16];
    int fd = -1;
    mg_status s = MG_E_NET;

    if (!t || !host || port == 0) return MG_E_ARG;
    mg_mt_transport_close(t);

    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    snprintf(port_str, sizeof(port_str), "%u", (unsigned)port);

    if (getaddrinfo(host, port_str, &hints, &res) != 0 || !res) return MG_E_NET;

    for (rp = res; rp; rp = rp->ai_next) {
        int flags, on = 1;
        fd = socket(rp->ai_family, rp->ai_socktype, rp->ai_protocol);
        if (fd < 0) continue;
#ifdef SO_NOSIGPIPE
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
#endif
#ifdef TCP_NODELAY
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &on, sizeof(on));
#endif
        {
            int rcv = 512 * 1024;
            setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &rcv, sizeof(rcv));
        }
        flags = fcntl(fd, F_GETFL, 0);
        if (flags >= 0) fcntl(fd, F_SETFL, flags | O_NONBLOCK);
        if (connect(fd, rp->ai_addr, rp->ai_addrlen) == 0) {
            s = MG_OK;
            break;
        }
        if (errno == EINPROGRESS) {
            struct pollfd pfd;
            int err = 0;
            socklen_t elen = sizeof(err);
            pfd.fd = fd;
            pfd.events = POLLOUT;
            pfd.revents = 0;
            if (poll(&pfd, 1, timeout_ms > 0 ? timeout_ms : 10000) > 0 &&
                getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &elen) == 0 && err == 0) {
                s = MG_OK;
                break;
            }
        }
        close(fd);
        fd = -1;
    }
    freeaddrinfo(res);
    if (s != MG_OK || fd < 0) return MG_E_NET;

    t->fd = fd;
    t->obfuscated = obfuscated ? 1 : 0;

    if (t->obfuscated) {
        uint8_t init[64], rev[48], enc_init[64];
        size_t i;
        do {
            s = mg_random_bytes(init, sizeof(init));
            if (s != MG_OK) { mg_mt_transport_close(t); return s; }
        } while (bad_obfs_prefix(init));

        init[56] = 0xefu; init[57] = 0xefu; init[58] = 0xefu; init[59] = 0xefu;
        init[60] = (uint8_t)(dc_id & 0xff);
        init[61] = (uint8_t)((dc_id >> 8) & 0xff);

        for (i = 0; i < 48u; ++i) rev[i] = init[55u - i];
        t->enc = mg_aes_ctr_new(init + 8, 32u, init + 40);
        t->dec = mg_aes_ctr_new(rev, 32u, rev + 32);
        if (!t->enc || !t->dec) {
            mg_mt_transport_close(t);
            return MG_E_CRYPTO;
        }
        s = mg_aes_ctr_apply(t->enc, init, enc_init, sizeof(init));
        if (s == MG_OK) {
            memcpy(init + 56, enc_init + 56, 8);
            s = write_all(t->fd, init, sizeof(init), timeout_ms > 0 ? timeout_ms : 10000);
        }
        mg_secure_zero(rev, sizeof(rev));
        mg_secure_zero(init, sizeof(init));
        mg_secure_zero(enc_init, sizeof(enc_init));
        if (s != MG_OK) {
            mg_mt_transport_close(t);
            return s;
        }
        t->sent_header = 1;
    }

    return MG_OK;
}

static mg_status transport_write(mg_mt_transport *t, const uint8_t *data, size_t len, int timeout_ms) {
    if (!t->obfuscated) return write_all(t->fd, data, len, timeout_ms);
    {
        uint8_t *tmp = (uint8_t *)malloc(len ? len : 1u);
        mg_status s;
        if (!tmp) return MG_E_NOMEM;
        s = mg_aes_ctr_apply(t->enc, data, tmp, len);
        if (s == MG_OK) s = write_all(t->fd, tmp, len, timeout_ms);
        mg_secure_zero(tmp, len);
        free(tmp);
        return s;
    }
}

static mg_status transport_read(mg_mt_transport *t, uint8_t *data, size_t len, int timeout_ms) {
    mg_status s = read_all(t->fd, data, len, timeout_ms);
    if (s != MG_OK) return s;
    if (t->obfuscated) s = mg_aes_ctr_apply(t->dec, data, data, len);
    return s;
}

mg_status mg_mt_transport_send(mg_mt_transport *t, const uint8_t *payload, size_t len) {
    uint8_t hdr[5];
    size_t hdr_len = 0;
    size_t words;
    mg_status s;

    if (!t || t->fd < 0 || !payload || len == 0 || (len % 4u) != 0) return MG_E_ARG;
    words = len / 4u;
    if (!t->sent_header) {
        uint8_t tag = 0xefu;
        s = transport_write(t, &tag, 1u, 10000);
        if (s != MG_OK) return s;
        t->sent_header = 1;
    }
    if (words < 127u) {
        hdr[0] = (uint8_t)words;
        hdr_len = 1u;
    } else if (words < 0x1000000u) {
        hdr[0] = 0x7fu;
        hdr[1] = (uint8_t)(words & 0xffu);
        hdr[2] = (uint8_t)((words >> 8) & 0xffu);
        hdr[3] = (uint8_t)((words >> 16) & 0xffu);
        hdr_len = 4u;
    } else {
        return MG_E_LIMIT;
    }
    s = transport_write(t, hdr, hdr_len, 10000);
    if (s != MG_OK) return s;
    return transport_write(t, payload, len, 15000);
}

mg_status mg_mt_transport_recv(mg_mt_transport *t, mg_writer *out_payload, int timeout_ms) {
    uint8_t first = 0;
    size_t words = 0, byte_len = 0;
    mg_status s;

    if (!t || t->fd < 0 || !out_payload) return MG_E_ARG;
    mg_writer_reset(out_payload);

    s = transport_read(t, &first, 1u, timeout_ms);
    if (s != MG_OK) return s;

    if (first == 0x7fu) {
        uint8_t ext[3];
        s = transport_read(t, ext, 3u, timeout_ms);
        if (s != MG_OK) return s;
        words = (size_t)ext[0] | ((size_t)ext[1] << 8) | ((size_t)ext[2] << 16);
    } else if ((first & 0x80u) != 0) {
        /* quick ack or transport error code (4 bytes) */
        uint8_t rest[3];
        s = transport_read(t, rest, 3u, timeout_ms);
        if (s != MG_OK) return s;
        return MG_E_NET;
    } else {
        words = (size_t)first;
    }

    if (words == 0 || words > (16u * 1024u * 1024u) / 4u) return MG_E_LIMIT;
    byte_len = words * 4u;
    s = mg_writer_reserve(out_payload, byte_len);
    if (s != MG_OK) return s;
    s = transport_read(t, out_payload->data, byte_len, timeout_ms);
    if (s == MG_OK) out_payload->len = byte_len;
    return s;
}
