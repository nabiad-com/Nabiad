import datetime as dt
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import bridge
import coo_backfill as cb
import coo_boundary

DAY=dt.date(2026,1,1)
def xml(content="",kind="Journal",guid="fixture",date="20260101",company="Fixture Co"):
    return f'<ENVELOPE><SVCURRENTCOMPANY>{company}</SVCURRENTCOMPANY><VOUCHER><GUID>{guid}</GUID><DATE>{date}</DATE><VOUCHERTYPENAME>{kind}</VOUCHERTYPENAME>{content}</VOUCHER></ENVELOPE>'
def parse(s):
    return cb.parse_export(s,"Fixture Co",DAY,DAY,1)[0]
def led(name,a):return f'<ALLLEDGERENTRIES.LIST><LEDGERNAME>{name}</LEDGERNAME><AMOUNT>{a}</AMOUNT></ALLLEDGERENTRIES.LIST>'
def inv(q="2.5 kg",alloc=""):
    return f'<INVENTORYENTRIESIN.LIST><STOCKITEMNAME>Fixture Item</STOCKITEMNAME><ACTUALQTY>{q}</ACTUALQTY><BATCHALLOCATIONS.LIST><GODOWNNAME>Fixture godown</GODOWNNAME><BATCHNAME>Fixture batch</BATCHNAME></BATCHALLOCATIONS.LIST>{alloc}</INVENTORYENTRIESIN.LIST>'
def alloc(name,a):return f'<ACCOUNTINGALLOCATIONS.LIST><LEDGERNAME>{name}</LEDGERNAME><AMOUNT>{a}</AMOUNT></ACCOUNTINGALLOCATIONS.LIST>'

class BackfillTests(unittest.TestCase):
    def test_financial_decimal_and_inventory(self):
        a=parse(xml(led("Debit","-$ 1 @ 125.50 = -Tk 125.50")+led("Credit","125.50")+inv()))
        self.assertEqual(cb.classification(a),"financial")
        self.assertEqual([e["amount_cents"] for e in a["entries"]],[-12550,12550])
        self.assertEqual(a["inventory"][0]["quantity"],"2.5")
        self.assertEqual(a["inventory"][0]["direction"],"in")
        self.assertEqual(a["inventory"][0]["batches"][0]["godownname"],"Fixture godown")
    def test_custom_explicit_mapping(self):
        a=parse(xml(inv(),kind="Fixture Custom"))
        self.assertEqual(cb.classification(a),"unmapped")
        self.assertEqual(cb.classification(a,{"Fixture Custom":"inventory"}),"inventory")
        self.assertEqual(cb.classification(a,{"Fixture Custom":"financial"}),"held")
    def test_orders_not_stock_movements(self):
        self.assertEqual(cb.classification(parse(xml(inv(),kind="Sales Order"))),"order")
    def test_missing_ledger_qty_and_bad_amount(self):
        for a in (parse(xml(inv(""),kind="Stock Journal")),parse(xml(inv("0 kg"),kind="Stock Journal")),parse(xml(led("Debit","abc")+led("Credit","100"))),parse(xml(led("Debit","-100")+led("Credit","90")))):
            self.assertEqual(cb.classification(a),"held")
    def test_balancing_allocation_and_discard_guard(self):
        a=parse(xml(led("Party","-100")+inv(alloc=alloc("Sales","100")),kind="Sales"))
        self.assertEqual(cb.classification(a),"financial")
        self.assertEqual(len(a["entries"]),2)
        b=parse(xml(inv(alloc=alloc("Sales","100")),kind="Stock Journal"))
        self.assertIn("accounting_without_direct_ledger",b["issues"])
        self.assertEqual(cb.classification(b),"held")
        c=parse(xml(led("Debit","-100")+led("Credit","100")+inv(alloc=alloc("Wrong","90")),kind="Sales"))
        self.assertIn("unexplained_allocation",c["issues"])
    def test_scope_and_exact_count(self):
        for s in (xml(company="Other"),xml(date="20260102"),xml(guid="bad id"),"<!DOCTYPE x>"+xml(),xml().replace("</ENVELOPE>",xml().split("<VOUCHER>")[1].split("</ENVELOPE>")[0]+"</ENVELOPE>")):
            with self.assertRaises(Exception):parse(s)
    def test_canonical_duplicate(self):
        s=xml(guid="fixture").replace("</ENVELOPE>",'<VOUCHER><GUID>FIXTURE</GUID><DATE>20260101</DATE><VOUCHERTYPENAME>Journal</VOUCHERTYPENAME></VOUCHER></ENVELOPE>')
        with self.assertRaises(cb.BackfillError):cb.parse_export(s,"Fixture Co",DAY,DAY,2)
    def test_utf16_declaration_and_offline_cli(self):
        with tempfile.TemporaryDirectory() as d:
            path=Path(d)/"fixture.xml"
            path.write_bytes(('<?xml version="1.0" encoding="UTF-16"?>'+xml(inv(),kind="Stock Journal")).encode("utf-16"))
            self.assertEqual(cb.classification(parse(cb.read_xml(path))),"inventory")
            args=["--coo-backfill","--xml",str(path),"--company","Fixture Co","--confirm-company","Fixture Co","--from","2026-01-01","--to","2026-01-01","--expected-count","1"]
            with patch.object(bridge,"http_json",side_effect=AssertionError("no network")):
                self.assertEqual(bridge.main(args),0)
                self.assertEqual(bridge.main(args+["--apply"]),6)
    def test_apply_locked_before_file_or_login(self):
        args=["--xml","missing.xml","--company","Fixture Co","--confirm-company","Fixture Co","--from","2026-01-01","--to","2026-01-01","--expected-count","1","--apply"]
        with patch.object(cb,"read_xml",side_effect=AssertionError("no file")),patch.object(bridge,"sb_login",side_effect=AssertionError("no login")):
            self.assertEqual(cb.main(args),6)
        with self.assertRaises(coo_boundary.ActivationBlocked):cb.apply_rows({},{},"Fixture Co",[])
    def test_batch_and_malformed_response(self):
        row=parse(xml(led("Debit","-10")+led("Credit","10")))
        self.assertEqual([len(b) for b in cb.batches([row]*101)],[50,50,1])
        with patch.object(coo_boundary,"LIVE_ACTIVATION_APPROVED",True),patch.object(bridge,"http_json",return_value=[]):
            with self.assertRaises(cb.BackfillError):cb.apply_rows({"supabase_url":coo_boundary.COO_SUPABASE,"companies":["Fixture Co"]},{},"Fixture Co",[row])

if __name__=="__main__":unittest.main()
