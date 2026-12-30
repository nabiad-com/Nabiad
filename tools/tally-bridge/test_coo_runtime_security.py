"""No real network: production guard and offline activation are tested unpatched."""
import datetime as dt
import unittest
from unittest.mock import patch
import bridge, coo_boundary as cb, nightly_sync as ns, updater

class Security(unittest.TestCase):
    def test_offline_candidate_refuses_real_endpoints(self):
        with patch.object(bridge,"isolated_open") as op:
            self.assertEqual(bridge.main(["--config","nonexistent.json","--upload"]),6)
            with self.assertRaises(cb.ActivationBlocked):
                bridge.tally_post("http://127.0.0.1:9000", "<ENVELOPE/>")
            with self.assertRaises(cb.ActivationBlocked):
                bridge.http_json("GET",cb.COO_SUPABASE+"/rest/v1/tally_vouchers",{})
            op.assert_not_called()
        with patch("socket.create_connection") as op:
            self.assertFalse(ns.port_open("http://127.0.0.1:9000")); op.assert_not_called()
        with patch.object(ns.subprocess,"run") as run:
            self.assertEqual(ns.main([]),6)
            self.assertFalse(ns.install_schedule()[0]); self.assertFalse(ns.run_schedule_now()[0])
            self.assertFalse(ns.remove_schedule())
            run.assert_not_called()
    def test_offline_low_level_transport_and_credentials(self):
        with patch.object(cb,"build_opener") as opener, patch.object(ns,"open",create=True) as file:
            with self.assertRaises(cb.ActivationBlocked):
                cb.isolated_open(None, 1)
            with self.assertRaises(cb.ActivationBlocked):
                ns.save_secret("synthetic@example.invalid", "synthetic")
            with self.assertRaises(cb.ActivationBlocked):
                ns.load_secret()
            self.assertFalse(ns.have_secret())
            opener.assert_not_called()
            file.assert_not_called()
    def test_updater_denies_manual_network_install_and_rollback(self):
        with patch.object(updater.urllib.request,"urlopen") as net, patch.object(updater.subprocess,"Popen") as proc:
            for call in (lambda:updater.check("1.8.0"), lambda:updater.http_get("https://invalid.example"),
                         lambda:updater.http_download("https://invalid.example","never"), lambda:updater.apply_source_update({},"never"),
                         lambda:updater.rollback("never"),lambda:updater.run_installer("never"),lambda:updater.restart_app("never")):
                with self.assertRaises(updater.UpdateError):call()
            net.assert_not_called();proc.assert_not_called()
    def test_import_and_xml_entity_denied_even_inside_fixture(self):
        with patch.object(cb,"LIVE_ACTIVATION_APPROVED",True),patch.object(bridge,"isolated_open") as op:
            with self.assertRaises(cb.ActivationBlocked):
                bridge.tally_post("http://127.0.0.1:12345","<ENVELOPE><TALLYREQUEST>Import</TALLYREQUEST></ENVELOPE>")
            op.assert_not_called()
        with self.assertRaises(bridge.DataMismatch):
            bridge.parse_root('<!DOCTYPE x [<!ENTITY a "x">]><ENVELOPE>&a;</ENVELOPE>')
    def test_empty_source_day_never_soft_deleted_1_2_3(self):
        day=dt.date(2026,11,2)
        for count in (1,2,3):
            rows=[{"guid":f"g{i}","vdate":str(day)} for i in range(count)]
            with patch.object(bridge,"http_json",return_value=rows) as call:
                self.assertEqual(bridge.sb_mark_deleted({"supabase_url":"fixture"},{}, "Co A",[day], [],set()),0)
                self.assertEqual([c.args[0] for c in call.call_args_list],["GET"])
    def test_partial_source_positive_day_can_soft_delete(self):
        day=dt.date(2026,11,2)
        rows=[{"guid":"a","vdate":str(day)}, {"guid":"b","vdate":str(day)}]
        with patch.object(bridge,"http_json",side_effect=[rows,None]) as call:
            self.assertEqual(bridge.sb_mark_deleted({"supabase_url":"fixture"},{}, "Co A",[day], ["a"],{str(day)}),1)
            self.assertEqual([c.args[0] for c in call.call_args_list],["GET","PATCH"])
    def test_zero_status_and_invalid_identity_fail_closed(self):
        for xml in ('<ENVELOPE><STATUS>0</STATUS></ENVELOPE>', '<ENVELOPE><VOUCHER><DATE>20261102</DATE></VOUCHER></ENVELOPE>'):
            with patch.object(bridge,"tally_post",return_value=xml),self.assertRaises(bridge.DataMismatch):
                bridge.fetch_day({"tally_url":"fixture","pause_seconds":0},"Co A",dt.date(2026,11,2),lambda _:None)
if __name__=="__main__":unittest.main()
