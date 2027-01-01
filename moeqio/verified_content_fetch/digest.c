#include <openssl/evp.h>
#include <openssl/sha.h>
#include <string.h>

int moeqio_matches_sha256_field(const unsigned char *body, size_t size,
                                 const unsigned char *field, size_t length) {
    static const char prefix[] = "sha-256=:";
    unsigned char hash[SHA256_DIGEST_LENGTH];
    unsigned char encoded[4 * ((sizeof(hash) + 2) / 3) + 1];
    const size_t n = sizeof(prefix) - 1;
    if (length != n + sizeof(encoded) || memcmp(field, prefix, n) ||
        field[length - 1] != ':')
        return 0;
    if (!SHA256(size ? body : (const unsigned char *)"", size, hash))
        return 0;
    int written = EVP_EncodeBlock(encoded, hash, sizeof(hash));
    return written == (int)sizeof(encoded) - 1 && !memcmp(field + n, encoded, written);
}
