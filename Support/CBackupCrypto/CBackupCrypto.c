// Linux test bridge only. Apple production builds use CryptoKit and CommonCrypto.
#include "CBackupCrypto.h"
#ifdef __linux__
#include <openssl/evp.h>
#include <openssl/rand.h>
int lv_random(uint8_t *out, int size) { return RAND_bytes(out, size); }
int lv_sha256(const uint8_t *input, size_t size, uint8_t *out) {
    unsigned int length = 0;
    return EVP_Digest(input, size, out, &length, EVP_sha256(), NULL) == 1 && length == 32;
}
int lv_pbkdf2(const uint8_t *password, int size, const uint8_t *salt, int salt_size, int rounds, uint8_t *key) {
    return PKCS5_PBKDF2_HMAC((const char *)password, size, salt, salt_size, rounds, EVP_sha256(), 32, key);
}
int lv_gcm(int encrypt, const uint8_t *key, const uint8_t *nonce, const uint8_t *aad, int aad_size,
           const uint8_t *input, int size, uint8_t *output, uint8_t *tag) {
    EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
    if (!ctx) return 0;
    int length = 0, final = 0;
    int ok = EVP_CipherInit_ex(ctx, EVP_aes_256_gcm(), NULL, NULL, NULL, encrypt) == 1 &&
        EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_IVLEN, 12, NULL) == 1 &&
        EVP_CipherInit_ex(ctx, NULL, NULL, key, nonce, encrypt) == 1 &&
        EVP_CipherUpdate(ctx, NULL, &length, aad, aad_size) == 1 &&
        EVP_CipherUpdate(ctx, output, &length, input, size) == 1;
    if (ok && !encrypt) ok = EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_TAG, 16, tag) == 1;
    if (ok) ok = EVP_CipherFinal_ex(ctx, output + length, &final) == 1;
    if (ok && encrypt) ok = EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_GET_TAG, 16, tag) == 1;
    EVP_CIPHER_CTX_free(ctx);
    return ok;
}
#endif
