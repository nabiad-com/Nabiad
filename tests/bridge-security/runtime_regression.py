"""Existing fixture regression, with explicit test-only loopback seam."""
import pathlib,sys,unittest
from urllib.parse import urlsplit
from unittest.mock import patch
sys.path.insert(0,str(pathlib.Path(__file__).resolve().parents[2]/"tools/tally-bridge"))
import coo_boundary,bridge,test_bridge
original=test_bridge.T._upload
def upload(self,srv_url,tally,out,extra,args):
    target=urlsplit(srv_url)
    assert target.scheme=="http" and target.hostname=="127.0.0.1" and target.port and not target.username
    def only_mock(url):
        p=urlsplit(url)
        assert (p.scheme,p.netloc)==(target.scheme,target.netloc) and (p.path=="/auth/v1/token" or p.path.startswith("/rest/v1/"))
        return url
    with patch.object(bridge,"require_coo_url",only_mock):
        return original(self,srv_url,tally,out,extra,args)
test_bridge.T._upload=upload
with patch.object(coo_boundary,"LIVE_ACTIVATION_APPROVED",True):
    result=unittest.TextTestRunner(verbosity=2).run(unittest.defaultTestLoader.loadTestsFromModule(test_bridge))
raise SystemExit(0 if result.wasSuccessful() else 1)
