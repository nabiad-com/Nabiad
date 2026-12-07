"""Fail-closed network boundary for the independent COO Bridge."""
from urllib.parse import urlsplit
from urllib.request import build_opener, ProxyHandler, HTTPRedirectHandler
from urllib.error import HTTPError

class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise HTTPError(req.full_url, code, "COO Bridge refuses redirects", headers, fp)


def isolated_open(request, timeout):
    """Never forward credentials or Tally XML through proxy/redirect."""
    return build_opener(ProxyHandler({}), NoRedirect()).open(request, timeout=timeout)


COO_SUPABASE = "https://qllipgerovlypjokfvpx.supabase.co"


def require_coo_url(url):
    """Accept only the COO HTTPS origin, including API paths."""
    if any(ord(c) <= 32 or ord(c) == 127 for c in url):
        raise ValueError("Invalid endpoint characters")
    p = urlsplit(url)
    if (p.scheme != "https" or p.netloc != urlsplit(COO_SUPABASE).netloc
            or p.fragment):
        raise ValueError("COO Bridge refuses a non-COO database endpoint")
    return url


def require_local_tally(url):
    """Accept only explicit local HTTP ports; never a remote Tally server."""
    if any(ord(c) <= 32 or ord(c) == 127 for c in url):
        raise ValueError("Invalid endpoint characters")
    p = urlsplit(url)
    if (p.scheme != "http" or p.hostname not in {"127.0.0.1", "::1"}
            or p.username is not None or p.password is not None
            or not p.port or p.path not in {"", "/"} or p.query or p.fragment):
        raise ValueError("COO Bridge requires an explicit loopback Tally URL")
    return url
