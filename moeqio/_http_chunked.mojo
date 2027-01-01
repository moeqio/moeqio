"""Incremental chunk framing without extensions or trailers (RFC 9112 §7.1)."""


struct _ChunkDecoder(Movable):
    comptime SIZE = 0
    comptime SIZE_LF = 1
    comptime DATA = 2
    comptime DATA_CR = 3
    comptime DATA_LF = 4
    comptime FINAL_CR = 5
    comptime FINAL_LF = 6
    comptime DONE = 7
    var phase: Int
    var digits: Int
    var remaining: Int
    var overhead: Int

    def __init__(out self):
        self.phase = Self.SIZE
        self.digits = 0
        self.remaining = 0
        self.overhead = 0

    def feed(mut self, b: UInt8, mut body: List[UInt8], limit: Int) raises:
        if self.phase == Self.DATA:
            body.append(b)
            self.remaining -= 1
            if self.remaining == 0:
                self.phase = Self.DATA_CR
            return
        if self.phase == Self.DONE:
            raise Error("trailing bytes")
        self.overhead += 1
        if self.overhead > 8192:
            raise Error("chunk framing limit exceeded")
        if self.phase == Self.SIZE:
            if b == 13 and self.digits:
                self.phase = Self.SIZE_LF
                return
            var digit: Int
            if 48 <= Int(b) <= 57:
                digit = Int(b) - 48
            elif 65 <= Int(b) <= 70:
                digit = Int(b) - 55
            elif 97 <= Int(b) <= 102:
                digit = Int(b) - 87
            else:
                raise Error("invalid chunk size")
            self.digits += 1
            if self.digits > 16:
                raise Error("chunk size line too long")
            var budget = limit - len(body)
            if digit > budget or self.remaining > (budget - digit) // 16:
                raise Error("decoded body limit exceeded")
            self.remaining = self.remaining * 16 + digit
        elif self.phase == Self.DATA_CR or self.phase == Self.FINAL_CR:
            if b != 13:
                raise Error("expected chunk CR")
            self.phase = (
                Self.DATA_LF if self.phase == Self.DATA_CR else Self.FINAL_LF
            )
        else:
            if b != 10:
                raise Error("expected chunk LF")
            if self.phase == Self.SIZE_LF:
                self.phase = Self.DATA if self.remaining else Self.FINAL_CR
            elif self.phase == Self.DATA_LF:
                self.digits = 0
                self.phase = Self.SIZE
            else:
                self.phase = Self.DONE
