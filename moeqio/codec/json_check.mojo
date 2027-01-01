"""Bounded, byte-oriented JSON recognizer; see examples/json_check/README.md."""

from ._json_pointer import _tokens


comptime MAX_JSON_DEPTH = 128
"""Max json depth for json check."""


@fieldwise_init
struct _Parser[o: Origin[mut=False]]:
    var data: Span[UInt8, Self.o]
    var pos: Int

    def peek(self) -> Int:
        return Int(self.data[self.pos]) if self.pos < len(self.data) else -1

    def eat(mut self, c: Int) -> Bool:
        if self.peek() != c:
            return False
        self.pos += 1
        return True

    def fail(self, why: String) raises:
        raise Error(why + " at byte " + String(self.pos))

    def space(mut self):
        while True:
            var c = self.peek()
            if c != 32 and c != 9 and c != 10 and c != 13:
                return
            self.pos += 1

    def digits(mut self) raises:
        var start = self.pos
        while 48 <= self.peek() <= 57:
            self.pos += 1
        if self.pos == start:
            self.fail("expected digit")

    def number(mut self) raises:
        _ = self.eat(45)
        if not self.eat(48):
            self.digits()
        if self.eat(46):
            self.digits()
        if self.eat(69) or self.eat(101):
            _ = self.eat(43) or self.eat(45)
            self.digits()

    def literal(mut self, word: StringLiteral) raises:
        for c in StringSpan(word).as_bytes():
            if not self.eat(Int(c)):
                self.fail("invalid literal")

    def quad(mut self) raises -> Int:
        var code = 0
        for _ in range(4):
            var c = self.peek()
            if 48 <= c <= 57:
                code = code * 16 + c - 48
            elif 97 <= (c | 32) <= 102:
                code = code * 16 + (c | 32) - 87
            else:
                self.fail("expected hex digit")
            self.pos += 1
        return code

    def escape(mut self) raises -> Int:
        if self.eat(117):  # uXXXX; require UTF-16 pairs for non-scalars
            var code = self.quad()
            if 0xD800 <= code <= 0xDBFF:
                if not (self.eat(92) and self.eat(117)):
                    self.fail("expected low surrogate escape")
                var low = self.quad()
                if not (0xDC00 <= low <= 0xDFFF):
                    self.fail("expected low surrogate")
                return 0x10000 + ((code - 0xD800) << 10) + low - 0xDC00
            elif 0xDC00 <= code <= 0xDFFF:
                self.fail("unpaired low surrogate")
            return code
        var escaped = self.peek()
        for c in StringSpan('"/\\bfnrt').as_bytes():
            if self.eat(Int(c)):
                if escaped == 98:
                    return 8
                if escaped == 102:
                    return 12
                if escaped == 110:
                    return 10
                if escaped == 114:
                    return 13
                if escaped == 116:
                    return 9
                return escaped
        self.fail("invalid escape")
        return -1

    def utf8_scalar(mut self) raises:
        var lead = self.peek()
        if not (0xC2 <= lead <= 0xF4):
            self.fail("invalid UTF-8 lead")
        self.pos += 1
        var count = 1 if lead < 0xE0 else (2 if lead < 0xF0 else 3)
        # Constrain the first continuation to rule out overlongs, surrogate
        # code points and values beyond U+10FFFF. EOF (-1) never matches.
        var low = 0xA0 if lead == 0xE0 else (0x90 if lead == 0xF0 else 0x80)
        var high = 0x9F if lead == 0xED else (0x8F if lead == 0xF4 else 0xBF)
        for _ in range(count):
            if not (low <= self.peek() <= high):
                self.fail("invalid UTF-8 continuation")
            self.pos += 1
            low = 0x80
            high = 0xBF

    def string_body(mut self) raises:
        while not self.eat(34):
            if self.eat(92):
                _ = self.escape()
            elif self.peek() < 32:
                self.fail("control byte or EOF in string")
            elif self.peek() >= 128:
                self.utf8_scalar()
            else:
                self.pos += 1

    def value(mut self, remaining: Int) raises:
        self.space()
        var c = self.peek()
        if c == 91 or c == 123:
            if remaining == 0:
                self.fail("JSON depth limit exceeded")
            self.pos += 1
            var object = c == 123
            var close = 125 if object else 93
            self.space()
            if self.eat(close):
                return
            while True:
                if object:
                    if not self.eat(34):
                        self.fail("expected member name")
                    self.string_body()
                    self.space()
                    if not self.eat(58):
                        self.fail("expected colon")
                self.value(remaining - 1)
                self.space()
                if self.eat(close):
                    return
                if not self.eat(44):
                    self.fail("expected comma or closing delimiter")
                self.space()
        elif self.eat(34):
            self.string_body()
        elif c == 116:
            self.literal("true")
        elif c == 102:
            self.literal("false")
        elif c == 110:
            self.literal("null")
        elif c == 45 or 48 <= c <= 57:
            self.number()
        else:
            self.fail("expected JSON value")

    def key_matches(mut self, token: StringSpan) raises -> Bool:
        # Input is already valid. Compare UTF-8 bytes without buffering the key.
        var want = token.as_bytes()
        var i = 0
        var equal = True
        while not self.eat(34):
            if self.eat(92):
                var decoded = chr(self.escape())
                for b in decoded.as_bytes():
                    equal = equal and i < len(want) and want[i] == b
                    i += 1
            else:
                equal = (
                    equal and i < len(want) and want[i] == self.data[self.pos]
                )
                self.pos += 1
                i += 1
        return equal and i == len(want)

    def locate(
        mut self, tokens: List[String], level: Int, depth: Int
    ) raises -> Tuple[Int, Int]:
        self.space()
        if level == len(tokens):
            var start = self.pos
            self.value(depth)
            return (start, self.pos)
        var object = self.eat(123)
        if not object and not self.eat(91):
            raise Error("cannot traverse a JSON scalar")
        var close = 125 if object else 93
        var token = StringSpan(tokens[level])
        var index = -1
        if not object:
            if not token or (
                len(token.as_bytes()) > 1 and token.startswith("0")
            ):
                raise Error("invalid array index")
            index = 0
            for b in token.as_bytes():
                if not (48 <= Int(b) <= 57):
                    raise Error("invalid array index")
                var digit = Int(b) - 48
                if index > (Int.max - digit) // 10:
                    raise Error("array index out of range")
                index = 10 * index + digit
        self.space()
        var item = 0
        var member_pos = -1
        while not self.eat(close):
            var selected = item == index
            if object:
                self.pos += 1  # opening quote
                selected = self.key_matches(token)
                self.space()
                self.pos += 1  # colon
            if selected:
                if not object:  # Array indices are unique by construction.
                    return self.locate(tokens, level + 1, depth - 1)
                if member_pos >= 0:
                    raise Error("ambiguous JSON Pointer member")
                member_pos = self.pos
            self.value(depth - 1)
            item += 1
            self.space()
            if self.eat(44):
                self.space()
        if member_pos < 0:
            raise Error("JSON Pointer target not found")
        self.pos = member_pos
        return self.locate(tokens, level + 1, depth - 1)


def check_json(data: Span[UInt8, _], max_bytes: Int, max_depth: Int) raises:
    """Accept exactly one JSON value; limits are inclusive and count bytes/containers.

    Args:
        data: Data (Span[UInt8, _]).
        max_bytes: Max bytes (Int).
        max_depth: Max depth (Int).

    Raises:
        Reported failures include: invalid JSON limits; JSON byte limit exceeded.
    """
    if max_bytes < 0 or not (0 <= max_depth <= MAX_JSON_DEPTH):
        raise Error("invalid JSON limits")
    if len(data) > max_bytes:
        raise Error("JSON byte limit exceeded")
    var parser = _Parser(data, 0)
    parser.value(max_depth)
    parser.space()
    if parser.pos != len(data):
        parser.fail("unexpected trailing data")


def json_pointer(
    data: Span[UInt8, _], max_bytes: Int, max_depth: Int, path: StringSpan
) raises -> Tuple[Int, Int]:
    """Validate the document and return the selected value's half-open byte range.

    Args:
        data: Data (Span[UInt8, _]).
        max_bytes: Max bytes (Int).
        max_depth: Max depth (Int).
        path: Path to use.

    Returns:
        The Tuple[Int, Int] result of `json_pointer`.

    Raises:
        Propagates errors from the underlying json check operations.
    """
    check_json(data, max_bytes, max_depth)
    var tokens = _tokens(path)
    var parser = _Parser(data, 0)
    return parser.locate(tokens, 0, max_depth)