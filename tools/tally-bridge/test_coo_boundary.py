import unittest
from coo_boundary import COO_SUPABASE, require_coo_url, require_local_tally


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
        ):
            with self.subTest(url=url), self.assertRaises(ValueError):
                require_local_tally(url)


if __name__ == "__main__":
    unittest.main()
