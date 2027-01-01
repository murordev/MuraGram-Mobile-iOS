#ifndef MG_OPUS_WAV_H
#define MG_OPUS_WAV_H

/* Decodes an Ogg Opus voice file to a 48 kHz 16-bit PCM WAV file for AVAudioPlayer.
   Returns 0 on success, non-zero on error. */
int mg_decode_ogg_opus_to_wav(const char *ogg_path, const char *wav_path);

#endif
