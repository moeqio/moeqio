"""Read a checked root object in wire order without indexing or copying its values."""
from ..json_check import check_json, _Parser


@fieldwise_init
struct ObjectField[o: Origin[mut=False]](Movable):
    """Object field with name, value.

    Parameters:
        o: Origin of the borrowed storage.
    """

    var name: String
    """Name for ObjectField."""
    var value: Span[UInt8, Self.o]
    """Value for ObjectField."""


struct ObjectFields[o: Origin[mut=False]]:
    """Object fields with _parser, _depth.

    Parameters:
        o: Origin of the borrowed storage.
    """

    var _parser: _Parser[Self.o]
    var _depth: Int

    def __init__(
        out self,
        data: Span[UInt8, Self.o],
        max_bytes: Int,
        max_depth: Int,
        *,
        non_object: StringLiteral = "expected JSON object",
    ) raises:
        """Initialize ObjectFields using the supplied configuration.

        Args:
            data: Data (Span[UInt8, Self.o]).
            max_bytes: Max bytes (Int).
            max_depth: Max depth (Int).
            non_object: Non object (StringLiteral). Defaults to "expected JSON object".

        Raises:
            Propagates errors from the underlying object fields operations.
        """
        # Validate the tail before exposing even the first member.
        check_json(data, max_bytes, max_depth)
        self._parser = _Parser(data, 0)
        self._depth = max_depth - 1
        self._parser.space()
        if not self._parser.eat(123):
            raise Error(non_object)
        self._parser.space()

    def next(mut self) raises -> Optional[ObjectField[Self.o]]:
        """Next for ObjectFields.

        Returns:
            The Optional[ObjectField[Self.o]] result of `next`.

        Raises:
            Propagates errors from the underlying object fields operations.
        """
        ref p = self._parser
        if p.peek() == 125:
            return None
        if not p.eat(34):
            p.fail("expected member name")
        var key = List[UInt8]()
        while not p.eat(34):
            if p.eat(92):
                var scalar = chr(p.escape())
                for b in scalar.as_bytes():
                    key.append(b)
            else:
                key.append(p.data[p.pos])
                p.pos += 1
        p.space()
        if not p.eat(58):
            p.fail("expected colon")
        p.space()
        var start = p.pos
        p.value(self._depth)
        var value = p.data[start : p.pos]
        p.space()
        if p.eat(44):
            p.space()
        return ObjectField(
            String(StringSpan(unsafe_from_utf8=Span(key))), value
        )