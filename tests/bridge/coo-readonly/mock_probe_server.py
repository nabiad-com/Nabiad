from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import sys, xml.etree.ElementTree as ET
class Handler(BaseHTTPRequestHandler):
    count=0
    day_count=0
    def do_POST(self):
        content=self.rfile.read(int(self.headers['Content-Length']))
        h=ET.fromstring(content).find('HEADER')
        assert h.findtext('TALLYREQUEST')=='Export'
        if h.findtext('ID')=='DayBook':
            assert h.findtext('TYPE')=='Data'
            root=ET.fromstring(content)
            v=root.find('./BODY/DESC/STATICVARIABLES')
            assert v.findtext('SVCURRENTCOMPANY')=='Synthetic Factory'
            assert all(v.findtext(k)=='2-Jan-2026' and v.find(k).get('TYPE')=='Date' for k in ('SVCURRENTDATE','SVFROMDATE','SVTODATE'))
            Handler.day_count+=1
            if Handler.day_count==2:
                self.send_response(302)
                self.send_header('Location',f'http://127.0.0.1:{self.server.server_port}/redirected')
                self.end_headers();return
            data=b'<ENVELOPE><VOUCHER REMOTEID="beta_2"><DATE TYPE="Date">2-Jan-2026</DATE></VOUCHER><VOUCHER><DATE>20260102</DATE><GUID>Alpha-1</GUID></VOUCHER></ENVELOPE>'
            self.send_response(200);self.send_header('Content-Type','text/xml')
            self.send_header('Content-Length',str(len(data)));self.end_headers();self.wfile.write(data)
            return
        assert h.findtext('ID')=='List of Companies'
        assert h.findtext('TYPE')=='Collection' 
        Handler.count+=1
        if Handler.count==2:
            self.send_response(302)
            # A redirected request would return success; the test must reject the 302.
            self.send_header('Location',f'http://127.0.0.1:{self.server.server_port}/redirected')
            self.end_headers()
            return
        data=b'<ENVELOPE><BODY><COMPANY NAME="Synthetic A"/><COMPANY><NAME>Synthetic B</NAME></COMPANY></BODY></ENVELOPE>'
        self.send_response(200);self.send_header('Content-Type','text/xml')
        self.send_header('Content-Length',str(len(data)));self.end_headers();self.wfile.write(data)
    def do_GET(self):
        self.send_response(200);self.end_headers();self.wfile.write(b'<ENVELOPE><COMPANY NAME="Redirected"/></ENVELOPE>')
    def log_message(self,*args): pass
with HTTPServer(('127.0.0.1',0),Handler) as s:
    Path(sys.argv[1]).write_text(str(s.server_port),encoding='ascii')
    s.serve_forever()
