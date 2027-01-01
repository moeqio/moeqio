"""Bounded unsigned integer fields for checked JSON objects and UTF-8 forms."""
from moeqio.codec.object_fields import ObjectFields
from moeqio.codec.form_urlencoded import FormPair, decode_form
from moeqio.decimal_bound import parse_decimal


@fieldwise_init
struct FieldError(Copyable, Movable):
    """Field error with field, code."""

    var field: String
    """Field for FieldError."""
    var code: String
    """Code for FieldError."""


@fieldwise_init
struct FieldResult(Copyable, Movable):
    """Field result with value, error."""

    var value: Optional[UInt64]
    """Value for FieldResult."""
    var error: Optional[FieldError]
    """Error for FieldResult."""


struct IntegerField(Copyable, Movable):
    """Integer field with name, minimum, maximum, read_default."""

    var name: String
    """Name for IntegerField."""
    var minimum: UInt64
    """Minimum for IntegerField."""
    var maximum: UInt64
    """Maximum for IntegerField."""
    var read_default: Optional[UInt64]
    """Read default for IntegerField."""

    def __init__(
        out self,
        var name: String,
        minimum: UInt64,
        maximum: UInt64,
        read_default: Optional[UInt64] = None,
    ) raises:
        """Initialize IntegerField using the supplied configuration.

        Args:
            name: Name (String) transferred to the callee.
            minimum: Minimum (UInt64).
            maximum: Maximum (UInt64).
            read_default: Read default (Optional[UInt64]). Defaults to None.

        Raises:
            Reported failures include: invalid integer field bounds or default.
        """
        if minimum > maximum or (
            read_default and not (minimum <= read_default.value() <= maximum)
        ):
            raise Error("invalid integer field bounds or default")
        self.name = name^
        self.minimum = minimum
        self.maximum = maximum
        self.read_default = read_default

    def _fail(self, code: StringLiteral) -> FieldResult:
        return FieldResult(None, FieldError(self.name.copy(), String(code)))

    def _missing(self, use_default: Bool) -> FieldResult:
        if use_default and self.read_default:
            return FieldResult(self.read_default, None)
        return self._fail("missing")

    def _parse(self, token: Span[UInt8, _], form: Bool) -> FieldResult:
        if not form and StringSpan(unsafe_from_utf8=token) == "null":
            return self._fail("null")
        if not len(token):
            return self._fail("integer")
        for digit in token:
            if digit < 48 or digit > 57:
                return self._fail("integer")
        try:
            var n = parse_decimal(token, self.maximum, form)
            if n >= self.minimum:
                return FieldResult(n, None)
        except:
            pass
        return self._fail("out_of_range")


def json_integer(
    field: IntegerField, data: Span[UInt8, _], *, use_default: Bool = False
) raises -> FieldResult:
    """Json integer for input fields.

    Args:
        field: Field (IntegerField).
        data: Data (Span[UInt8, _]).
        use_default: Use default (Bool). Defaults to False.

    Returns:
        The FieldResult result of `json_integer`.

    Raises:
        Propagates errors from the underlying input fields operations.
    """
    var members = ObjectFields(data, 65536, 16)
    var result = field._missing(use_default)
    var seen = False
    while True:
        var member = members.next()
        if not member:
            break
        ref item = member.value()
        if item.name == field.name:
            if seen:
                return field._fail("duplicate")
            seen = True
            result = field._parse(item.value, False)
    return result^


struct QueryFields(Movable):
    """Owned, ordered query snapshot. Construct once per request target."""

    var _pairs: List[FormPair]
    var _present: Bool
    var _valid: Bool

    def __init__(out self, target: String):
        """Decode after the first '?'. Invalid UTF-8 or limits invalidate all reads.

        Args:
            target: Request target including any raw query string.
        """
        var sep = target.find("?").or_else(-1)
        self._present = sep >= 0
        self._valid = True
        self._pairs = List[FormPair]()
        if self._present:
            try:
                self._pairs = decode_form(target.as_bytes()[sep + 1 :])
            except:
                self._valid = False

    def present(self) -> Bool:
        """Check for a query separator without requiring valid fields.

        Returns:
            True for a target with '?', including an empty or invalid query.
        """
        return self._present

    def pairs(self) raises -> ref[self._pairs] List[FormPair]:
        """Borrow decoded entries in wire order.

        Returns:
            The snapshot's entries including duplicates, empty if absent.

        Raises:
            If form decoding failed or a query limit was exceeded.
        """
        if not self._valid:
            raise Error("invalid_form")
        return self._pairs

    def integer(self, field: IntegerField, *, use_default: Bool = True) -> FieldResult:
        """Match query_uint: only absence permits a default. Reject repeated
        decoded names for this scalar, even if their values agree. Other
        duplicates are retained. Whole-query errors take precedence.

        Args:
            field: Scalar name, bounds and optional default.
            use_default: Allow the field default when the name is absent.

        Returns:
            The checked integer or a field error, including invalid_form.
        """
        if not self._valid:
            return field._fail("invalid_form")
        var found = -1
        for i in range(len(self._pairs)):
            if self._pairs[i].key == field.name:
                if found >= 0:
                    return field._fail("duplicate")
                found = i
        if found < 0:
            return field._missing(use_default)
        return field._parse(self._pairs[found].value.as_bytes(), True)


def form_integer(
    field: IntegerField, data: Span[UInt8, _], *, use_default: Bool = False
) raises -> FieldResult:
    """Form integer for input fields.

    Args:
        field: Field (IntegerField).
        data: Data (Span[UInt8, _]).
        use_default: Use default (Bool). Defaults to False.

    Returns:
        The FieldResult result of `form_integer`.

    Raises:
        Propagates errors from the underlying input fields operations.
    """
    var pairs = decode_form(data)
    var result = field._missing(use_default)
    var seen = False
    for item in pairs:
        if item.key == field.name:
            if seen:
                return field._fail("duplicate")
            seen = True
            result = field._parse(item.value.as_bytes(), True)
    return result^