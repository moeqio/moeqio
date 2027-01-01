from moeqio.http_wire import WireRequest
from moeqio.router import Router, RouteResult
from moeqio.web_service import dispatch_wire as service_dispatch


def dispatch_wire(
    router: Router,
    request: WireRequest,
    handler: def(RouteResult, WireRequest) raises thin -> List[UInt8],
    max_response_body_bytes: Int,
) raises -> List[UInt8]:
    return service_dispatch(router, request, handler, max_response_body_bytes)
