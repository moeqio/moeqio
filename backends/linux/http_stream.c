#include <curl/curl.h>
// Typed adapters for variadic options and CURLMsg. All borrows end at cleanup.
int mq_stream_options(CURL *c, const char *url, const char *ca, const char *method,
    struct curl_slist *headers, long upload, long length, long connect_ms, long total_ms,
    void *ctx, curl_write_callback header, curl_write_callback body, curl_read_callback read_cb,
    curl_xferinfo_callback progress, long head) {
#define SET(k,v) do { CURLcode rc = curl_easy_setopt(c, CURLOPT_##k, v); if (rc) return rc; } while (0)
    SET(URL,url); SET(PROTOCOLS_STR,"https"); SET(PROXY,"");
    SET(DISALLOW_USERNAME_IN_URL,1L); SET(FOLLOWLOCATION,0L);
    SET(HTTP_VERSION,(long)CURL_HTTP_VERSION_1_1);
    SET(SSL_VERIFYPEER,1L); SET(SSL_VERIFYHOST,2L);
    if (ca) { SET(CAINFO,ca); SET(CAPATH,NULL); }
    SET(NOSIGNAL,1L); SET(CONNECTTIMEOUT_MS,connect_ms); SET(TIMEOUT_MS,total_ms);
    SET(CUSTOMREQUEST,method); SET(HTTPHEADER,headers);
    SET(UPLOAD,upload); SET(NOBODY,head); SET(INFILESIZE_LARGE,(curl_off_t)length);
    SET(READFUNCTION,read_cb); SET(READDATA,ctx);
    SET(HTTP_TRANSFER_DECODING,0L);
    SET(HEADERFUNCTION,header); SET(HEADERDATA,ctx);
    SET(WRITEFUNCTION,body); SET(WRITEDATA,ctx);
    SET(XFERINFOFUNCTION,progress); SET(XFERINFODATA,ctx); SET(NOPROGRESS,0L);
    return 0;
}
int mq_stream_result(CURLM *m) {
    int remaining;
    CURLMsg *msg = curl_multi_info_read(m, &remaining);
    return msg && msg->msg == CURLMSG_DONE ? (int)msg->data.result : -1;
}
