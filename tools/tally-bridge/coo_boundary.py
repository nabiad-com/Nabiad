"""Fail-closed network boundary for the independent COO Bridge."""
from urllib.parse import urlsplit

COO_SUPABASE = "https://qllipgerovlypjokfvpx.supabase.co"


def require_coo_url(url):
    """Accept only the COO HTTPS origin, including API paths."""
    p = urlsplit(url)
    if (p.scheme != "https" or p.netloc != urlsplit(COO_SUPABASE).netloc
            or p.fragment):
        raise ValueError("COO Bridge refuses a non-COO database endpoint")
    return url


def require_local_tally(url):
    """Accept only explicit local HTTP ports; never a remote Tally server."""
    p = urlsplit(url)
    if (p.scheme != "http" or p.hostname not in {"127.0.0.1", "::1"}
            or p.username is not None or p.password is not None
            or p.port is None or p.path not in {"", "/"} or p.query or p.fragment):
        raise ValueError("COO Bridge requires an explicit loopback Tally URL")
    return url
