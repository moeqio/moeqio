"""Bounded synchronous HTTPS transfers on Linux. See examples/http_stream."""
from std.ffi import external_call, c_int
from moeqio.https_sse import _now


def _observe(ctx: Int, data: List[UInt8]) -> Bool:
    return True

def _done(ctx: Int) -> Bool:
    return True

def _cancel(ctx: Int) -> Bool:
    return False

def _pull(ctx: Int, offset: Int, amount: Int) -> List[UInt8]:
    return List[UInt8]()

struct StreamRequest(Movable):
    """One transfer. Hooks run inline on the calling worker."""
    var url: String
    """Absolute HTTPS target."""
    var method: String
    """Request verb, initially GET."""
    var ca: String
    """CA bundle path or - for system trust."""
    var headers: List[String]
    """Alternating field names and values in submission order."""
    var body: List[UInt8]
    """Buffered upload bytes when pull mode is disabled."""
    var upload_size: Int
    """Exact pull length in bytes; -1 selects the buffered body."""
    var max_upload: Int
    """Upper bound on outgoing body bytes."""
    var max_response: Int
    """Response body byte limit even when collection is disabled."""
    var max_headers: Int
    """Header budget in bytes."""
    var connect_ms: Int
    """Connection timeout in milliseconds."""
    var first_byte_ms: Int
    """First byte budget in milliseconds."""
    var idle_ms: Int
    """Idle interval limit in milliseconds."""
    var total_ms: Int
    """Overall transfer deadline in milliseconds from start."""
    var collect: Bool
    """Keep response bytes in the result when true."""
    var sse: Bool
    """Require an event stream response."""
    var context: Int
    """Opaque callback state kept alive by the caller through return."""
    var pull: def(Int, Int, Int) thin -> List[UInt8]
    """Supply upload bytes for the given context, offset and maximum length."""
    var observe: def(Int, List[UInt8]) thin -> Bool
    """Inspect each block before forwarding; false rejects the block."""
    var complete: def(Int) thin -> Bool
    """Return false to reject completion after delivery."""
    var cancelled: def(Int) thin -> Bool
    """Return true to request cancellation at the next check."""

    def __init__(out self, var url: String, var method: String = "GET", var ca: String = "-"):
        """Create a bounded request without starting network I/O.

        Args:
            url: Absolute HTTPS endpoint.
            method: HTTP verb, default GET.
            ca: Trust bundle path or - for system trust."""
        self.url = url^
        self.method = method^
        self.ca = ca^
        self.headers = List[String]()
        self.body = List[UInt8]()
        self.upload_size = -1
        self.max_upload = 8388608
        self.max_response = 8388608
        self.max_headers = 32768
        self.connect_ms = 5000
        self.first_byte_ms = 10000
        self.idle_ms = 15000
        self.total_ms = 60000
        self.collect = True
        self.sse = False
        self.context = 0
        self.pull = _pull
        self.observe = _observe
        self.complete = _done
        self.cancelled = _cancel

    def header(mut self, name: String, value: String):
        """Append a field pair for validation before network I/O.

        Args:
            name: Header name without the colon.
            value: Field value without line endings."""
        self.headers.append(name.copy())
        self.headers.append(value.copy())

@fieldwise_init
struct StreamResult(Movable):
    """Owned response and terminal outcome. Never replace a committed response."""
    var kind: String
    """Transfer outcome; check separately from application success."""
    var status: Int
    """HTTP status when available."""
    var committed: Bool
    """Downstream output has begun; do not retry or replace the response."""
    var received: Int
    """Response body byte count."""
    var uploaded: Int
    """Outgoing body byte count, not a commit receipt."""
    var curl_code: Int
    """Native libcurl result code."""
    var headers: List[String]
    """Alternating lowercase response field names and values."""
    var body: List[UInt8]
    """Owned response bytes retained by collection."""

    def header(self, name: String) -> String:
        """Look up a response header case insensitively.

        Args:
            name: Field name without the colon.

        Returns:
            Copy of the first matching value or an empty string if absent."""
        for i in range(0,len(self.headers),2):
            if self.headers[i] == name.lower():
                return self.headers[i+1].copy()
        return ""

comptime _Q = Pointer[StreamRequest, MutUntrackedOrigin]
comptime _B = Pointer[UInt8, MutUntrackedOrigin]

@fieldwise_init
struct _Transfer(Movable):
    var q: _Q
    var r: StreamResult
    var fd: c_int
    var start: Int
    var last: Int
    var header_bytes: Int
    var ready: Bool
    var length: Int
    var chunked: Bool
    var phase: Int
    var remaining: Int
    var digits: Int

    def fail(mut self, var kind: String) -> Bool:
        if self.r.kind == "pending":
            self.r.kind = kind^
        return False

    def check(mut self) -> Bool:
        if self.r.kind != "pending":
            return False
        ref q = self.q[]
        if q.cancelled(q.context) or (self.fd >= 0 and external_call["mq_socket_poll", c_int](self.fd,c_int(0),c_int(0)) > 0):
            return self.fail("cancelled")
        var now = _now()
        if now-self.start >= q.total_ms:
            return self.fail("total_timeout")
        if not self.header_bytes and now-self.start >= q.first_byte_ms:
            return self.fail("first_byte_timeout")
        if self.header_bytes and now-self.last >= q.idle_ms:
            return self.fail("idle_timeout")
        return True

    def put(mut self, addr: Int, n: Int) -> Bool:
        var sent = 0
        while sent < n:
            if not self.check():
                return False
            var k = external_call["mq_send",Int](self.fd,addr+sent,n-sent)
            if k > 0:
                sent += k
                continue
            var err = external_call["__errno_location",Pointer[c_int,MutUntrackedOrigin]]()[]
            if k < 0 and err == 4:
                continue
            if k < 0 and err == 11:
                _ = external_call["mq_socket_poll",c_int](self.fd,c_int(1),c_int(5))
                continue
            return self.fail("cancelled")
        return True

    def text(mut self, value: String) -> Bool:
        return self.put(Int(value.as_bytes().unsafe_ptr()),len(value.as_bytes()))

    def begin(mut self) -> Bool:
        if self.fd < 0 or self.r.committed:
            return True
        var media = String("text/event-stream" if self.q[].sse else "application/octet-stream")
        self.r.committed = True
        return self.text(String("HTTP/1.1 ", self.r.status, " OK\r\nContent-Type: ",media,"\r\nCache-Control: no-store\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n"))

    def deliver(mut self, addr: Int, n: Int) -> Bool:
        ref q = self.q[]
        if n > q.max_response-self.r.received:
            return self.fail("response_limit")
        var data = List[UInt8](length=n,fill=0)
        _ = external_call["memcpy",Int](Int(data.unsafe_ptr()),addr,n)
        self.r.received += n
        if not q.observe(q.context,data):
            return self.fail("observer_error")
        if self.fd < 0:
            if q.collect:
                self.r.body.extend(data^)
            return True
        var line = String("\r\n")
        var hexes = String("0123456789abcdef")
        var left = n
        while left:
            var i = left & 15
            line = String(hexes[byte=i:i+1],line)
            left >>= 4
        return self.check() and self.begin() and self.text(line) and self.put(addr,n) and self.text("\r\n")

comptime _P = Pointer[_Transfer, MutUntrackedOrigin]

def _token(name: String) -> Bool:
    for b in name.as_bytes():
        if not (48<=b<=57 or 65<=b<=90 or 97<=b<=122 or b in String("!#$%&'*+-.^_`|~").as_bytes()):
            return False
    return len(name.as_bytes()) > 0

def _number(text: String) -> Int:
    var n = 0
    if not text:
        return -1
    for b in text.as_bytes():
        if b < 48 or b > 57 or n > 922337203685477579:
            return -1
        n = n*10 + Int(b)-48
    return n

def _field(mut t: _Transfer, line: String) -> Bool:
    if line.startswith("HTTP/1.") and not t.r.status and len(line.as_bytes()) >= 12 and line.as_bytes()[8] == 32:
        t.r.status = _number(String(line[byte=9:12]))
        return 100 <= t.r.status <= 599 and t.r.status != 101
    if not line:
        if t.r.status < 100:
            return False
        if t.r.status < 200:
            t.r.status = 0
            t.r.headers.clear()
            return not t.chunked and t.length < 0
        t.ready = True
        if t.r.status >= 300:
            return t.fail("http_error")
        if t.q[].method == "HEAD":
            t.length = 0
            t.chunked = False
        if t.r.status == 204:
            if t.chunked or t.length > 0:
                return False
            t.length = 0
        if t.length < 0 and not t.chunked:
            return False
        if t.length > t.q[].max_response:
            return t.fail("response_limit")
        var media = t.r.header("content-type").lower()
        if t.q[].sse and (t.r.status != 200 or (media != "text/event-stream" and not media.startswith("text/event-stream;"))):
            return t.fail("media_error")
        return True
    var pos = line.find(":")
    if not pos:
        return False
    var name = String(line[byte=0:pos.value()]).lower()
    var value = String(line[byte=pos.value()+1:]).strip()
    if not _token(name):
        return False
    if name == "content-length":
        if t.chunked or t.length >= 0:
            return False
        t.length = _number(String(value))
        if t.length < 0:
            return False
    if name == "transfer-encoding":
        if t.chunked or t.length >= 0 or String(value).lower() != "chunked":
            return False
        t.chunked = True
    if name == "content-encoding" and String(value).lower() != "identity":
        return t.fail("encoding_error")
    if name == "content-type" and name in t.r.headers:
        return False
    t.r.headers.append(name^)
    t.r.headers.append(String(value))
    return True

def _head(addr: Int, size: Int, count: Int, ctx: Int) abi("C") -> Int:
    ref t = _P(unsafe_from_address=ctx)[]
    var n = size*count
    if not t.check() or n<2 or t.ready:
        return 0
    if n > t.q[].max_headers-t.header_bytes:
        _ = t.fail("header_limit")
        return 0
    t.header_bytes += n
    t.last = _now()
    var raw = _B(unsafe_from_address=addr)
    var line = List[UInt8]()
    for i in range(n-2):
        var b = raw[unsafe_offset=i]
        if (b<32 and b!=9) or b>126:
            _ = t.fail("framing_error")
            return 0
        line.append(b)
    if raw[unsafe_offset=n-2] != 13 or raw[unsafe_offset=n-1] != 10 or not _field(t,String(unsafe_from_utf8=line)):
        _ = t.fail("framing_error")
        return 0
    return n

# Require exact CRLFs, including after the zero chunk. Reject trailers/extensions.
def _chunks(mut t: _Transfer, addr: Int, n: Int) -> Bool:
    var i = 0
    while i<n:
        if t.phase == 2:
            var k = min(n-i,t.remaining)
            if not t.deliver(addr+i,k):
                return False
            i += k
            t.remaining -= k
            if not t.remaining:
                t.phase = 3
            continue
        var b = Int(_B(unsafe_from_address=addr)[unsafe_offset=i])
        i += 1
        if t.phase == 0:
            if b == 13 and t.digits:
                t.phase = 1
                continue
            if 48<=b<=57:
                b -= 48
            elif 97 <= (b|32) <= 102:
                b = (b|32)-87
            else:
                return False
            t.digits += 1
            if t.digits > 15:
                return False
            t.remaining = 16*t.remaining+b
            if t.remaining > t.q[].max_response-t.r.received:
                return t.fail("response_limit")
        elif t.phase == 1 and b == 10:
            t.phase = 2 if t.remaining else 5
            t.digits = 0
        elif (t.phase == 3 or t.phase == 5) and b == 13:
            t.phase += 1
        elif (t.phase == 4 or t.phase == 6) and b == 10:
            t.phase = 0 if t.phase == 4 else 7
        else:
            return False
    return True

def _write(addr: Int, size: Int, count: Int, ctx: Int) abi("C") -> Int:
    ref t = _P(unsafe_from_address=ctx)[]
    var n = size*count
    if not t.check() or not n:
        return 0
    t.last = _now()
    if t.ready:
        if t.chunked:
            if _chunks(t,addr,n):
                return n
        elif n<=t.length-t.r.received and t.deliver(addr,n):
            return n
    _ = t.fail("framing_error")
    return 0

def _read(addr: Int, size: Int, count: Int, ctx: Int) abi("C") -> Int:
    ref t = _P(unsafe_from_address=ctx)[]
    ref q = t.q[]
    if not t.check():
        return 0x10000000
    var off = t.r.uploaded
    var cap = min(size*count,16384)
    if q.upload_size < 0:
        var n = min(cap,len(q.body)-off)
        if n:
            _ = external_call["memcpy",Int](addr,Int(q.body.unsafe_ptr())+off,n)
        t.r.uploaded += n
        return n
    cap = min(cap,q.upload_size-off)
    if not cap:
        return 0
    var block = q.pull(q.context,off,cap)
    if not block or len(block)>cap or not t.check():
        _ = t.fail("upload_error")
        return 0x10000000
    _ = external_call["memcpy",Int](addr,Int(block.unsafe_ptr()),len(block))
    t.r.uploaded += len(block)
    return len(block)

def _progress(ctx: Int,a: Int,b: Int,c: Int,d: Int) abi("C") -> c_int:
    return c_int(0) if _P(unsafe_from_address=ctx)[].check() else c_int(1)


def _valid(q: StreamRequest, fd: Int) -> Bool:
    if fd < -1 or fd > 2147483647 or not q.url.startswith("https://") or len(q.url.as_bytes()) > 8192 or "\x00" in q.url or not q.ca or "\x00" in q.ca or len(q.ca.as_bytes()) > 4096:
        return False
    if q.method not in [String("GET"),"POST","PUT","PATCH","DELETE","HEAD","OPTIONS"]:
        return False
    if q.max_upload < 0 or q.max_response < 0 or not 1 <= q.max_headers <= 1048576 or len(q.headers)%2:
        return False
    if q.upload_size < -1 or q.upload_size > q.max_upload or len(q.body)>q.max_upload or (q.upload_size>=0 and q.body):
        return False
    if (q.method == "HEAD" or q.method == "GET") and (q.body or q.upload_size>0):
        return False
    for ms in [q.total_ms,q.connect_ms,q.idle_ms,q.first_byte_ms]:
        if not 1 <= ms <= 2147483647:
            return False
    var left = q.max_headers
    for i in range(0,len(q.headers),2):
        left -= len(q.headers[i].as_bytes())+len(q.headers[i+1].as_bytes())+4
        if left < 0 or not _token(q.headers[i]):
            return False
        var key = q.headers[i].lower()
        if key in [String("host"),"content-length","transfer-encoding","expect","connection","upgrade","te","trailer","accept-encoding","proxy-authorization"]:
            return False
        for b in q.headers[i+1].as_bytes():
            if b<32 or b>126:
                return False
    return True


def _perform(p: _P, easy: Int, multi: Int, headers: Int, length: Int) -> Int:
    ref q = p[].q[]
    var url = String(q.url,"\x00")
    var method = String(q.method,"\x00")
    var ca = String(q.ca,"\x00")
    var upload = length>0 or q.method in [String("POST"),"PUT","PATCH"]
    var code = external_call["mq_stream_options",c_int](easy,url.as_bytes().unsafe_ptr(),Int(0) if q.ca=="-" else Int(ca.as_bytes().unsafe_ptr()),method.as_bytes().unsafe_ptr(),headers,Int(upload),length,q.connect_ms,q.total_ms,p,_head,_write,_read,_progress,Int(q.method=="HEAD"))
    if code:
        return Int(code)
    if external_call["curl_multi_add_handle",c_int](multi,easy):
        return -1
    var running = c_int(0)
    var rc = -1
    while p[].check():
        if external_call["curl_multi_perform",c_int](multi,Pointer(to=running)):
            break
        if not running:
            rc = Int(external_call["mq_stream_result",c_int](multi))
            break
        if external_call["curl_multi_poll",c_int](multi,Int(0),c_int(0),c_int(10),Int(0)):
            break
    _ = external_call["curl_multi_remove_handle",c_int](multi,easy)
    return rc


def _request(p: _P, easy: Int, multi: Int, mut headers: Int, length: Int) -> Int:
    ref q = p[].q[]
    for i in range(0,len(q.headers)+2,2):
        var line = String("Expect:\x00")
        if i<len(q.headers):
            line = String(q.headers[i],": " if q.headers[i+1] else ";",q.headers[i+1],"\x00")
        var node = external_call["curl_slist_append",Int](headers,line.as_bytes().unsafe_ptr())
        if not node:
            return -1
        headers = node
    return _perform(p,easy,multi,headers,length)


def stream_https(q: StreamRequest, fd: Int = -1) -> StreamResult:
    """Perform one verified HTTPS request on this blocking worker.

    Args:
        q: Borrowed request. Keep callbacks and their context alive until return.
        fd: Optional borrowed downstream socket. Caller closes on every return.

    Returns:
        Owned result. Only ok means complete. Never retry implicitly or send
        a replacement status when committed is true.
    """
    var result = StreamResult("pending",0,False,0,0,-1,List[String](),List[UInt8]())
    if not _valid(q,fd):
        result.kind = "invalid"
        return result^
    var now = _now()
    var t = _Transfer(_Q(unsafe_from_address=Int(Pointer(to=q))),result^,c_int(fd),now,now,0,False,-1,False,0,0,0)
    var length = len(q.body) if q.upload_size<0 else q.upload_size
    var easy = external_call["curl_easy_init",Int]()
    var multi = external_call["curl_multi_init",Int]()
    var headers = 0
    if easy and multi:
        var p = _P(unsafe_from_address=Int(Pointer(to=t)))
        var rc = _request(p,easy,multi,headers,length)
        t.r.curl_code = rc
    if easy:
        external_call["curl_easy_cleanup",NoneType](easy)
    if multi:
        _ = external_call["curl_multi_cleanup",c_int](multi)
    external_call["curl_slist_free_all",NoneType](headers)
    if t.check():
        if t.r.curl_code == 28:
            _ = t.fail("timeout")
        elif t.r.curl_code != 0:
            _ = t.fail("transport_error")
        elif not t.ready or t.r.uploaded != length or (t.chunked and t.phase!=7) or (not t.chunked and t.r.received!=t.length):
            _ = t.fail("incomplete")
        elif not q.complete(q.context):
            _ = t.fail("completion_error")
        elif t.check() and (fd<0 or (t.begin() and t.text("0\r\n\r\n"))):
            t.r.kind = "ok"
    var out_result = t.r^
    t.r = StreamResult("",0,False,0,0,-1,List[String](),List[UInt8]())
    return out_result^
