#include <zlib.h>

/* The Mojo caller bounds both lengths and provides one spare output byte.
   gzip-only mode checks CRC and ISIZE before reporting Z_STREAM_END. */
int moeqio_gzip_decode(const unsigned char *src, unsigned src_len,
                        unsigned char *dst, unsigned capacity, int concatenated) {
    z_stream stream = {0};
    if (inflateInit2(&stream, MAX_WBITS + 16) != Z_OK) return -1;
    stream.next_in = (Bytef *)src;
    stream.avail_in = src_len;
    stream.next_out = dst;
    stream.avail_out = capacity;
    int result = -1;
    for (;;) {
        int rc = inflate(&stream, Z_FINISH);
        if (!stream.avail_out) {
            result = -2;
            break;
        }
        if (rc != Z_STREAM_END) break;
        if (!stream.avail_in) {
            result = (int)(capacity - stream.avail_out);
            break;
        }
        /* Reset member state, retaining the input and output cursors and quotas. */
        if (!concatenated || inflateReset(&stream) != Z_OK) break;
    }
    if (inflateEnd(&stream) != Z_OK) return -1;
    return result;
}

int moeqio_gzip_member(const unsigned char *src, unsigned src_len,
                        unsigned char *dst, unsigned capacity) {
    return moeqio_gzip_decode(src, src_len, dst, capacity, 0);
}
