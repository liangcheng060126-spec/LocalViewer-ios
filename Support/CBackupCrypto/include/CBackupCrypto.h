#include <stddef.h>
#include <stdint.h>
int lv_random(uint8_t *out, int size);
int lv_sha256(const uint8_t *input, size_t size, uint8_t *out);
int lv_pbkdf2(const uint8_t *password, int size, const uint8_t *salt, int salt_size, int rounds, uint8_t *key);
int lv_gcm(int encrypt, const uint8_t *key, const uint8_t *nonce, const uint8_t *aad, int aad_size,
           const uint8_t *input, int size, uint8_t *output, uint8_t *tag);
