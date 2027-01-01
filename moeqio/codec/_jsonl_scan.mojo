from .json_check import MAX_JSON_DEPTH, check_json


comptime MAX_LINE = 8192


@fieldwise_init
struct JsonlReport(Movable):
    var valid: Int
    var invalid: Int
    var incomplete_tail: Int


struct JsonlScanner(Movable):
    var _line: List[UInt8]
    var _used: Int
    var _oversize: Bool
    var _valid: Int
    var _invalid: Int

    def __init__(out self):
        self._line = List[UInt8](length=MAX_LINE, fill=0)
        self._used = 0
        self._oversize = False
        self._valid = 0
        self._invalid = 0

    def feed(mut self, data: Span[UInt8, _]):
        for byte in data:
            if byte == 10:
                if self._oversize:
                    self._invalid += 1
                else:
                    try:
                        check_json(
                            Span(self._line)[: self._used],
                            MAX_LINE,
                            MAX_JSON_DEPTH,
                        )
                        self._valid += 1
                    except:
                        self._invalid += 1
                self._used = 0
                self._oversize = False
            elif self._used < MAX_LINE:
                self._line[self._used] = byte
                self._used += 1
            else:
                self._oversize = True

    def finish(deinit self) -> JsonlReport:
        return JsonlReport(self._valid, self._invalid, Int(self._used != 0))
