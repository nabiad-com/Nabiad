import unittest
from unittest.mock import patch
from urllib.error import HTTPError
from urllib.request import Request
from coo_boundary import COO_SUPABASE, require_coo_url, require_local_tally, isolated_open, NoRedirect


class BoundaryTests(unittest.TestCase):
    def test_database_target(self):
        for url in (COO_SUPABASE, COO_SUPABASE + "/auth/v1/token?grant_type=password"):
            self.assertEqual(require_coo_url(url), url)
        for url in (
            "https://another-project.supabase.co/rest/v1/",
            COO_SUPABASE + ".evil.invalid",
            COO_SUPABASE.replace("https:", "http:"),
            COO_SUPABASE + "@evil.invalid",
            COO_SUPABASE.replace("https://", "https://user@"),
            COO_SUPABASE + "#x",
        ):
            with self.subTest(url=url), self.assertRaises(ValueError):
                require_coo_url(url)

    def test_redirect_and_proxy_denial(self):
        req = Request(COO_SUPABASE)
        with self.assertRaises(HTTPError):
            NoRedirect().redirect_request(req, None, 302, "Found", {}, "https://other.invalid/")
        with patch("coo_boundary.LIVE_ACTIVATION_APPROVED", True), patch("coo_boundary.build_opener") as build:
            isolated_open(req, 7)
            proxy, redirect = build.call_args.args
            self.assertEqual(proxy.proxies, {})
            self.assertIsInstance(redirect, NoRedirect)
            build.return_value.open.assert_called_once_with(req, timeout=7)

    def test_local_tally_target(self):
        for url in ("http://127.0.0.1:19000", "http://[::1]:9000"):
            self.assertEqual(require_local_tally(url), url)
        for url in (
            "http://192.0.2.1:9000",
            "http://127.0.0.1",
            "http://127.0.0.1:9000/path",
            "http://127.0.0.1:9000?x=1",
            "http://user@127.0.0.1:9000",
            "https://127.0.0.1:9000",
            "http://127.0.0.1:65536",
            "http://127.0.0.1:0",
            "http://127.0.0.1:9000\t",
        ):
            with self.subTest(url=url), self.assertRaises(ValueError):
                require_local_tally(url)


if __name__ == "__main__":
    unittest.main()
