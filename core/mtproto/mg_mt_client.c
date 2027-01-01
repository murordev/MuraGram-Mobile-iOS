#include "mg_mt_client.h"
#include "mg_endian.h"
#include "mg_mt_handshake.h"
#include "mg_random.h"
#include "mg_tl_ids.h"
#include "mg_version_gate.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const mg_mt_dc_endpoint kDefaultDCs[] = {
    { 1, "149.154.175.53", 443 },
    { 2, "149.154.167.51", 443 },
    { 3, "149.154.175.100", 443 },
    { 4, "149.154.167.91", 443 },
    { 5, "91.108.56.130", 443 }
};

const mg_mt_dc_endpoint *mg_mt_default_dcs(size_t *count) {
    if (count) *count = sizeof(kDefaultDCs) / sizeof(kDefaultDCs[0]);
    return kDefaultDCs;
}

struct mg_mt_client {
    int32_t api_id_enc;
    int32_t api_id_mask;
    char app_version[48];
    char device_model[64];
    char system_version[48];
    char lang_code[16];

    int16_t dc_id;
    char host[64];
    uint16_t port;
    int is_test;

    uint8_t auth_key[MG_MT_AUTH_KEY_LEN];
    int has_auth_key;
    uint64_t salt;
    uint64_t session_id;
    int64_t time_offset;
    int32_t seq_no;
    uint32_t msg_counter;
    int inited_connection;

    mg_mt_transport *transport;
    mg_mt_update_cb update_cb;
    void *update_ctx;
};

mg_mt_client *mg_mt_client_new(int32_t api_id, const char *app_version,
                               const char *device_model, const char *system_version,
                               const char *lang_code) {
    uint64_t id_r = 0;
    mg_mt_client *c = (mg_mt_client *)calloc(1, sizeof(*c));
    if (!c) return NULL;
    mg_random_u64(&id_r);
    c->api_id_mask = (int32_t)(id_r & 0x7fffffffu);
    c->api_id_enc = api_id ^ c->api_id_mask;
    snprintf(c->app_version, sizeof(c->app_version), "%s", app_version ? app_version : "1.0.0");
    snprintf(c->device_model, sizeof(c->device_model), "%s", device_model ? device_model : "iPhone");
    snprintf(c->system_version, sizeof(c->system_version), "%s", system_version ? system_version : "iOS");
    snprintf(c->lang_code, sizeof(c->lang_code), "%s", lang_code ? lang_code : "en");
    c->dc_id = 2;
    snprintf(c->host, sizeof(c->host), "%s", kDefaultDCs[1].host);
    c->port = 443;
    c->transport = mg_mt_transport_new();
    mg_random_u64(&c->session_id);
    c->msg_counter = 1;
    return c;
}

void mg_mt_client_free(mg_mt_client *c) {
    if (!c) return;
    if (c->transport) mg_mt_transport_free(c->transport);
    c->api_id_enc = 0;
    c->api_id_mask = 0;
    mg_secure_zero(c->auth_key, sizeof(c->auth_key));
    free(c);
}

void mg_mt_client_set_dc(mg_mt_client *c, int16_t dc_id, const char *host, uint16_t port, int is_test) {
    if (!c) return;
    if (c->dc_id != dc_id) {
        c->has_auth_key = 0;
        mg_secure_zero(c->auth_key, sizeof(c->auth_key));
    }
    c->dc_id = dc_id;
    c->is_test = is_test ? 1 : 0;
    c->inited_connection = 0;
    if (host && host[0]) {
        snprintf(c->host, sizeof(c->host), "%s", host);
    } else if (dc_id >= 1 && dc_id <= 5) {
        snprintf(c->host, sizeof(c->host), "%s", kDefaultDCs[dc_id - 1].host);
    }
    c->port = port ? port : 443u;
    mg_mt_client_disconnect(c);
}

void mg_mt_client_set_auth_key(mg_mt_client *c, const uint8_t auth_key[MG_MT_AUTH_KEY_LEN], uint64_t salt, int64_t time_offset) {
    if (!c || !auth_key) return;
    memcpy(c->auth_key, auth_key, MG_MT_AUTH_KEY_LEN);
    c->has_auth_key = 1;
    c->salt = salt;
    c->time_offset = time_offset;
    c->inited_connection = 0;
}

int mg_mt_client_has_auth_key(const mg_mt_client *c) {
    return c && c->has_auth_key;
}

void mg_mt_client_get_auth_state(const mg_mt_client *c, uint8_t out_key[MG_MT_AUTH_KEY_LEN],
                                 uint64_t *out_salt, int64_t *out_time_offset, int16_t *out_dc_id) {
    if (!c) return;
    if (out_key) memcpy(out_key, c->auth_key, MG_MT_AUTH_KEY_LEN);
    if (out_salt) *out_salt = c->salt;
    if (out_time_offset) *out_time_offset = c->time_offset;
    if (out_dc_id) *out_dc_id = c->dc_id;
}

void mg_mt_client_set_update_callback(mg_mt_client *c, mg_mt_update_cb cb, void *ctx) {
    if (!c) return;
    c->update_cb = cb;
    c->update_ctx = ctx;
}

int mg_mt_client_is_connected(const mg_mt_client *c) {
    return c && c->transport && mg_mt_transport_is_connected(c->transport);
}

void mg_mt_client_disconnect(mg_mt_client *c) {
    if (!c) return;
    if (c->transport) mg_mt_transport_close(c->transport);
    c->inited_connection = 0;
}

mg_status mg_mt_client_connect(mg_mt_client *c) {
    mg_status s;
    if (!c || !c->transport) return MG_E_ARG;
    if (!mg_version_gate_is_mtproto_allowed()) return MG_E_STATE;
    if (mg_mt_transport_is_connected(c->transport) && c->has_auth_key) return MG_OK;

    s = mg_mt_transport_connect(c->transport, c->host, c->port, c->dc_id, 1, 10000);
    if (s != MG_OK) return s;

    if (!c->has_auth_key) {
        mg_mt_handshake_result hs;
        s = mg_mt_perform_handshake(c->transport, c->dc_id, c->is_test, &hs);
        if (s != MG_OK) {
            mg_mt_transport_close(c->transport);
            return s;
        }
        memcpy(c->auth_key, hs.auth_key, MG_MT_AUTH_KEY_LEN);
        c->has_auth_key = 1;
        c->salt = hs.server_salt;
        c->time_offset = hs.time_offset_sec;
        mg_secure_zero(&hs, sizeof(hs));
        mg_random_u64(&c->session_id);
        c->seq_no = 0;
        c->inited_connection = 0;
    }
    return MG_OK;
}

static mg_status send_ack(mg_mt_client *c, int64_t msg_id) {
    mg_arena a;
    mg_writer body, pkt;
    mg_tl_value *ack;
    mg_mt_envelope env;
    mg_status s;

    mg_arena_init(&a, 1024u, 64u * 1024u);
    mg_writer_init(&body, 128u, 4096u);
    mg_writer_init(&pkt, 256u, 8192u);

    ack = mg_tl_new_obj(&a, "msgs_ack");
    if (!ack) { s = MG_E_NOMEM; goto done; }
    mg_tl_set_i64_vec(&a, ack, "msg_ids", &msg_id, 1u);
    s = mg_tl_encode(ack, &body, NULL);
    if (s != MG_OK) goto done;

    env.salt = c->salt;
    env.session_id = c->session_id;
    env.message_id = mg_mt_make_msg_id(c->time_offset, &c->msg_counter, 1);
    env.seq_no = c->seq_no; /* non-content-related: even seq_no */
    env.body = body.data;
    env.body_len = body.len;
    s = mg_mt_encrypt_packet(c->auth_key, &env, &pkt);
    if (s == MG_OK) s = mg_mt_transport_send(c->transport, pkt.data, pkt.len);

done:
    mg_writer_free(&pkt);
    mg_writer_free(&body);
    mg_arena_free(&a);
    return s;
}

static mg_status encode_wrapped_request(mg_mt_client *c, const mg_tl_value *request, mg_writer *out_body) {
    if (c->inited_connection) {
        return mg_tl_encode(request, out_body, NULL);
    } else {
        mg_arena a;
        mg_tl_value *inv_layer, *init_conn;
        mg_status s;
        mg_arena_init(&a, 2048u, 256u * 1024u);
        inv_layer = mg_tl_new_obj(&a, "invokeWithLayer");
        init_conn = mg_tl_new_obj(&a, "initConnection");
        if (!inv_layer || !init_conn) {
            mg_arena_free(&a);
            return MG_E_NOMEM;
        }
    mg_tl_set_i32(&a, inv_layer, "layer", (int32_t)mg_tl_layer);
    mg_tl_set_i32(&a, init_conn, "api_id", (c->api_id_enc ^ c->api_id_mask));
    mg_tl_set_str(&a, init_conn, "device_model", c->device_model);
        mg_tl_set_str(&a, init_conn, "system_version", c->system_version);
        mg_tl_set_str(&a, init_conn, "app_version", c->app_version);
        mg_tl_set_str(&a, init_conn, "system_lang_code", c->lang_code);
        mg_tl_set_str(&a, init_conn, "lang_pack", "ios");
        mg_tl_set_str(&a, init_conn, "lang_code", c->lang_code);
        mg_tl_set(init_conn, "query", (mg_tl_value *)(uintptr_t)request);
        mg_tl_set(inv_layer, "query", init_conn);
        s = mg_tl_encode(inv_layer, out_body, NULL);
        mg_arena_free(&a);
        return s;
    }
}

static mg_status handle_rpc_payload(mg_mt_client *c, mg_arena *arena,
                                    const uint8_t *data, size_t len,
                                    int64_t expected_req_id, uint16_t result_ref,
                                    int *done, mg_tl_value **out_result,
                                    mg_mt_rpc_error *out_error, int *need_retry) {
    uint32_t ctor_id;
    mg_reader r;
    mg_status s;
    if (len < 4u) return MG_E_TRUNCATED;
    ctor_id = mg_get_u32le(data);

    /* gzip_packed#3072cfa1 */
    if (ctor_id == 0x3072cfa1u) {
        mg_writer unpacked;
        mg_writer_init(&unpacked, 4096u, 16u * 1024u * 1024u);
        s = mg_tl_unpack_gzip(data, len, &unpacked);
        if (s == MG_OK) {
            s = handle_rpc_payload(c, arena, unpacked.data, unpacked.len,
                                   expected_req_id, result_ref, done, out_result, out_error, need_retry);
        }
        mg_writer_free(&unpacked);
        return s;
    }

    /* msg_container#73f1f8dc */
    if (ctor_id == 0x73f1f8dcu) {
        uint32_t count = 0, i;
        mg_reader_init(&r, data + 4u, len - 4u);
        if (mg_read_u32le(&r, &count) != MG_OK) return MG_E_FORMAT;
        for (i = 0; i < count; ++i) {
            int64_t mid = 0;
            int32_t mseq = 0;
            uint32_t mlen = 0;
            mg_slice mbody;
            if (mg_read_i64le(&r, &mid) != MG_OK ||
                mg_read_i32le(&r, &mseq) != MG_OK ||
                mg_read_u32le(&r, &mlen) != MG_OK ||
                mg_read_slice(&r, mlen, &mbody) != MG_OK) return MG_E_FORMAT;
            if ((mseq & 1) != 0) send_ack(c, mid);
            s = handle_rpc_payload(c, arena, mbody.data, mbody.len,
                                   expected_req_id, result_ref, done, out_result, out_error, need_retry);
            if (s != MG_OK) return s;
        }
        return MG_OK;
    }

    /* rpc_result#f35c6d01 */
    if (ctor_id == 0xf35c6d01u) {
        int64_t req_msg_id = 0;
        const uint8_t *inner;
        size_t inner_len;
        uint32_t inner_id;
        if (len < 16u) return MG_E_FORMAT;
        req_msg_id = mg_get_i64le(data + 4u);
        if (req_msg_id != expected_req_id) return MG_OK;

        inner = data + 12u;
        inner_len = len - 12u;
        inner_id = mg_get_u32le(inner);
        if (inner_id == 0x3072cfa1u) {
            mg_writer unpacked;
            mg_writer_init(&unpacked, 4096u, 16u * 1024u * 1024u);
            s = mg_tl_unpack_gzip(inner, inner_len, &unpacked);
            if (s == MG_OK) {
                uint32_t uid = unpacked.len >= 4u ? mg_get_u32le(unpacked.data) : 0u;
                if (uid == MG_TL_ID_rpc_error) {
                    mg_tl_value *ev = NULL;
                    if (mg_tl_decode_all(arena, NULL, MG_TL_REF_ANY, unpacked.data, unpacked.len, &ev) == MG_OK) {
                        const uint8_t *msg = NULL; size_t ml = 0;
                        mg_tl_get_i32(ev, "error_code", &out_error->error_code);
                        if (mg_tl_get_bytes(ev, "error_message", &msg, &ml) == MG_OK) {
                            size_t cp = ml < sizeof(out_error->error_message) - 1u ? ml : sizeof(out_error->error_message) - 1u;
                            memcpy(out_error->error_message, msg, cp);
                            out_error->error_message[cp] = 0;
                        }
                    }
                    *done = 1;
                    c->inited_connection = 1;
                    mg_writer_free(&unpacked);
                    return MG_E_NET;
                }
                s = mg_tl_decode_all(arena, NULL, result_ref, unpacked.data, unpacked.len, out_result);
            }
            mg_writer_free(&unpacked);
            if (s == MG_OK) { *done = 1; c->inited_connection = 1; }
            return s;
        }
        if (inner_id == MG_TL_ID_rpc_error) {
            mg_tl_value *ev = NULL;
            if (mg_tl_decode_all(arena, NULL, MG_TL_REF_ANY, inner, inner_len, &ev) == MG_OK) {
                const uint8_t *msg = NULL; size_t ml = 0;
                mg_tl_get_i32(ev, "error_code", &out_error->error_code);
                if (mg_tl_get_bytes(ev, "error_message", &msg, &ml) == MG_OK) {
                    size_t cp = ml < sizeof(out_error->error_message) - 1u ? ml : sizeof(out_error->error_message) - 1u;
                    memcpy(out_error->error_message, msg, cp);
                    out_error->error_message[cp] = 0;
                }
            }
            *done = 1;
            c->inited_connection = 1;
            return MG_E_NET;
        }
        s = mg_tl_decode_all(arena, NULL, result_ref, inner, inner_len, out_result);
        if (s == MG_OK) { *done = 1; c->inited_connection = 1; }
        return s;
    }

    /* bad_server_salt#edab447b */
    if (ctor_id == MG_TL_ID_bad_server_salt) {
        mg_arena tmp;
        mg_tl_value *bs = NULL;
        mg_arena_init(&tmp, 1024u, 32u * 1024u);
        if (mg_tl_decode_all(&tmp, NULL, MG_TL_REF_ANY, data, len, &bs) == MG_OK) {
            int64_t new_salt = 0;
            if (mg_tl_get_i64(bs, "new_server_salt", &new_salt) == MG_OK) {
                c->salt = (uint64_t)new_salt;
                *need_retry = 1;
            }
        }
        mg_arena_free(&tmp);
        return MG_OK;
    }

    /* bad_msg_notification#a7eff811 */
    if (ctor_id == MG_TL_ID_bad_msg_notification) {
        mg_arena tmp;
        mg_tl_value *bm = NULL;
        mg_arena_init(&tmp, 1024u, 32u * 1024u);
        if (mg_tl_decode_all(&tmp, NULL, MG_TL_REF_ANY, data, len, &bm) == MG_OK) {
            int32_t err_code = 0;
            mg_tl_get_i32(bm, "error_code", &err_code);
            if (err_code == 16 || err_code == 17) {
                c->msg_counter += 4u;
            }
            *need_retry = 1;
        }
        mg_arena_free(&tmp);
        return MG_OK;
    }

    /* Server push Updates */
    if (c->update_cb &&
        (ctor_id == MG_TL_ID_updatesTooLong ||
         ctor_id == MG_TL_ID_updateShortMessage ||
         ctor_id == MG_TL_ID_updateShortChatMessage ||
         ctor_id == MG_TL_ID_updateShort ||
         ctor_id == MG_TL_ID_updatesCombined ||
         ctor_id == MG_TL_ID_updates ||
         ctor_id == MG_TL_ID_updateShortSentMessage)) {
        mg_arena tmp;
        mg_tl_value *uval = NULL;
        mg_arena_init(&tmp, 4096u, 1024u * 1024u);
        if (mg_tl_decode_all(&tmp, NULL, MG_TL_REF_ANY, data, len, &uval) == MG_OK && uval) {
            c->update_cb(c->update_ctx, uval);
        }
        mg_arena_free(&tmp);
        return MG_OK;
    }

    return MG_OK;
}

mg_status mg_mt_client_poll(mg_mt_client *c, mg_arena *arena, int timeout_ms) {
    mg_writer recv_pkt, plain_pkt;
    int first = 1, packets = 0;
    mg_status s = MG_OK;

    if (!c || !arena) return MG_E_ARG;
    if (!mg_version_gate_is_mtproto_allowed()) return MG_E_STATE;
    if (!c->has_auth_key) return MG_E_STATE;
    if (!mg_mt_transport_is_connected(c->transport)) return MG_E_NET;

    mg_writer_init(&recv_pkt, 4096u, 4u * 1024u * 1024u);
    mg_writer_init(&plain_pkt, 4096u, 4u * 1024u * 1024u);

    while (packets++ < 16) {
        int ready = mg_mt_transport_has_data(c->transport, first ? timeout_ms : 0);
        first = 0;
        if (ready < 0) {
            mg_mt_client_disconnect(c);
            s = MG_E_NET;
            break;
        }
        if (ready == 0) break;

        {
            mg_mt_envelope renv;
            int done = 0, need_retry = 0;
            s = mg_mt_transport_recv(c->transport, &recv_pkt, 5000);
            if (s != MG_OK) {
                mg_mt_client_disconnect(c);
                break;
            }
            s = mg_mt_decrypt_packet(c->auth_key, recv_pkt.data, recv_pkt.len, &plain_pkt, &renv);
            if (s != MG_OK) break;
            if ((renv.seq_no & 1) != 0) send_ack(c, renv.message_id);
            handle_rpc_payload(c, arena, renv.body, renv.body_len, 0, MG_TL_REF_ANY, &done, NULL, NULL, &need_retry);
        }
    }

    mg_writer_free(&plain_pkt);
    mg_writer_free(&recv_pkt);
    return s;
}

mg_status mg_mt_client_ping(mg_mt_client *c) {
    mg_arena a;
    mg_writer body, pkt;
    mg_tl_value *ping;
    mg_mt_envelope env;
    uint64_t pid = 0;
    mg_status s;

    if (!c || !c->has_auth_key) return MG_E_STATE;
    if (!mg_version_gate_is_mtproto_allowed()) return MG_E_STATE;
    if (!mg_mt_transport_is_connected(c->transport)) return MG_E_NET;

    mg_random_u64(&pid);
    mg_arena_init(&a, 512u, 16u * 1024u);
    mg_writer_init(&body, 64u, 1024u);
    mg_writer_init(&pkt, 128u, 2048u);

    ping = mg_tl_new_obj(&a, "ping");
    if (!ping) { s = MG_E_NOMEM; goto done; }
    mg_tl_set_i64(&a, ping, "ping_id", (int64_t)pid);
    s = mg_tl_encode(ping, &body, NULL);
    if (s != MG_OK) goto done;

    env.salt = c->salt;
    env.session_id = c->session_id;
    env.message_id = mg_mt_make_msg_id(c->time_offset, &c->msg_counter, 1);
    env.seq_no = c->seq_no;
    env.body = body.data;
    env.body_len = body.len;
    s = mg_mt_encrypt_packet(c->auth_key, &env, &pkt);
    if (s == MG_OK) s = mg_mt_transport_send(c->transport, pkt.data, pkt.len);

done:
    mg_writer_free(&pkt);
    mg_writer_free(&body);
    mg_arena_free(&a);
    return s;
}

mg_status mg_mt_client_rpc(mg_mt_client *c,
                           mg_arena *arena,
                           const mg_tl_value *request,
                           mg_tl_value **out_result,
                           mg_mt_rpc_error *out_error) {
    uint16_t result_ref = MG_TL_REF_ANY;
    mg_writer req_body, enc_pkt, recv_pkt, plain_pkt;
    mg_mt_rpc_error local_err;
    int attempt;
    mg_status s = MG_E_NET;

    if (out_result) *out_result = NULL;
    memset(&local_err, 0, sizeof(local_err));
    if (out_error) memset(out_error, 0, sizeof(*out_error));
    if (!c || !arena || !request || !out_result) return MG_E_ARG;
    if (!mg_version_gate_is_mtproto_allowed()) {
        if (out_error) {
            out_error->error_code = 426;
            snprintf(out_error->error_message, sizeof(out_error->error_message), "VERSION_GATE_BLOCKED");
        }
        return MG_E_STATE;
    }

    mg_tl_result_ref(request, &result_ref);
    mg_writer_init(&req_body, 512u, 1024u * 1024u);
    mg_writer_init(&enc_pkt, 1024u, 1024u * 1024u);
    mg_writer_init(&recv_pkt, 4096u, 16u * 1024u * 1024u);
    mg_writer_init(&plain_pkt, 4096u, 16u * 1024u * 1024u);

    for (attempt = 0; attempt < 3; ++attempt) {
        mg_mt_envelope env;
        int64_t req_msg_id;
        int done = 0, need_retry = 0, loops = 0;

        s = mg_mt_client_connect(c);
        if (s != MG_OK) break;

        mg_writer_reset(&req_body);
        s = encode_wrapped_request(c, request, &req_body);
        if (s != MG_OK) break;

        c->seq_no |= 1; /* content-related message uses odd seq_no */
        req_msg_id = mg_mt_make_msg_id(c->time_offset, &c->msg_counter, 1);
        env.salt = c->salt;
        env.session_id = c->session_id;
        env.message_id = req_msg_id;
        env.seq_no = c->seq_no;
        env.body = req_body.data;
        env.body_len = req_body.len;
        c->seq_no += 1; /* next odd will be +2 overall */

        mg_writer_reset(&enc_pkt);
        s = mg_mt_encrypt_packet(c->auth_key, &env, &enc_pkt);
        if (s != MG_OK) break;
        s = mg_mt_transport_send(c->transport, enc_pkt.data, enc_pkt.len);
        if (s != MG_OK) {
            mg_mt_client_disconnect(c);
            continue;
        }

        while (!done && !need_retry && loops++ < 32) {
            mg_mt_envelope renv;
            s = mg_mt_transport_recv(c->transport, &recv_pkt, 15000);
            if (s != MG_OK) {
                mg_mt_client_disconnect(c);
                need_retry = 1;
                break;
            }
            s = mg_mt_decrypt_packet(c->auth_key, recv_pkt.data, recv_pkt.len, &plain_pkt, &renv);
            if (s != MG_OK) break;
            if ((renv.seq_no & 1) != 0) send_ack(c, renv.message_id);
            s = handle_rpc_payload(c, arena, renv.body, renv.body_len,
                                   req_msg_id, result_ref, &done, out_result, &local_err, &need_retry);
            if (done || s != MG_OK) break;
        }

        if (done || (s != MG_OK && !need_retry)) break;
    }

    if (out_error) *out_error = local_err;
    if (plain_pkt.data && plain_pkt.cap > 0) mg_secure_zero(plain_pkt.data, plain_pkt.cap);
    if (req_body.data && req_body.cap > 0) mg_secure_zero(req_body.data, req_body.cap);
    mg_writer_free(&plain_pkt);
    mg_writer_free(&recv_pkt);
    mg_writer_free(&enc_pkt);
    mg_writer_free(&req_body);
    return s;
}
