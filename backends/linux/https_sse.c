#define _GNU_SOURCE
#include <curl/curl.h>
#include <poll.h>
#include <sys/socket.h>
#include <time.h>

long mq_clock_ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000 + t.tv_nsec / 1000000;
}
int mq_socket_poll(int fd, int writing, int ms) {
    struct pollfd f = {fd, POLLRDHUP | (writing ? POLLOUT : 0), 0};
    int rc = poll(&f, 1, ms);
    return rc <= 0 ? rc : writing ? !!(f.revents & POLLOUT) : 1;
}
ssize_t mq_send(int fd, const char *p, size_t n) {
    return send(fd, p, n, MSG_DONTWAIT | MSG_NOSIGNAL);
}
long mq_response_code(CURL *c) {
    long code = 0;
    return curl_easy_getinfo(c, CURLINFO_RESPONSE_CODE, &code) ? -1 : code;
}
char *mq_content_type(CURL *c) {
    char *type = NULL;
    return curl_easy_getinfo(c, CURLINFO_CONTENT_TYPE, &type) ? NULL : type;
}
long mq_header(CURL *c, const char *name, const char **value) {
    struct curl_header *h;
    CURLHcode rc = curl_easy_header(c, name, 0, CURLH_HEADER, -1, &h);
    if (rc == CURLHE_MISSING) return 0;
    if (rc != CURLHE_OK) return -1;
    *value = h->value;
    return (long)h->amount;
}
// Adapt variadic curl options to the synchronous Mojo call. No retained data.
int mq_https_perform(CURL *c, const char *url, const char *ca, long ms,
        void *ctx, curl_debug_callback debug, curl_write_callback write_cb,
        curl_xferinfo_callback progress) {
#define SET(k,v) do { CURLcode rc = curl_easy_setopt(c, CURLOPT_##k, v); if (rc) return rc; } while (0)
    SET(PROTOCOLS_STR, "https");
    SET(URL, url);
    SET(PROXY, "");
    SET(HTTP_VERSION, (long)CURL_HTTP_VERSION_1_1);
    SET(SSL_VERIFYPEER, 1L);
    SET(SSL_VERIFYHOST, 2L);
    if (ca) SET(CAINFO, ca);
    SET(NOSIGNAL, 1L);
    SET(TIMEOUT_MS, ms);
    SET(DEBUGFUNCTION, debug);
    SET(DEBUGDATA, ctx);
    SET(VERBOSE, 1L);
    SET(WRITEFUNCTION, write_cb);
    SET(WRITEDATA, ctx);
    SET(XFERINFOFUNCTION, progress);
    SET(XFERINFODATA, ctx);
    SET(NOPROGRESS, 0L);
#undef SET
    return curl_easy_perform(c);
}
