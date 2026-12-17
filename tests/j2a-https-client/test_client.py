import datetime
import http.server
import json
import os
import ssl
import tempfile
import threading
import unittest
from pathlib import Path
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa, ed25519
from cryptography.x509.oid import NameOID
from checkpoint_client import CheckpointClient, Hold, encode
if os.name!="nt" or os.environ.get("GITHUB_ACTIONS")!="true" or os.environ.get("RUNNER_ENVIRONMENT")!="github-hosted":
    raise RuntimeError("hosted fixture only")
TX="fixture-client"
BASE={"transaction":TX,"count":0,"tip":"0"*64}
NEXT={"transaction":TX,"count":1,"tip":"1"*64}
class Tests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp=tempfile.TemporaryDirectory()
        cls.key=ed25519.Ed25519PrivateKey.generate()
        ca=rsa.generate_private_key(public_exponent=65537,key_size=2048)
        leaf=rsa.generate_private_key(public_exponent=65537,key_size=2048)
        name=x509.Name([x509.NameAttribute(NameOID.COMMON_NAME,"AIMB fixture CA")])
        server=x509.Name([x509.NameAttribute(NameOID.COMMON_NAME,"localhost")])
        now=datetime.datetime.now(datetime.timezone.utc)
        def builder(subject,issuer,pub):
            return x509.CertificateBuilder().subject_name(subject).issuer_name(issuer).public_key(pub).serial_number(x509.random_serial_number()).not_valid_before(now-datetime.timedelta(minutes=1)).not_valid_after(now+datetime.timedelta(hours=1))
        root=builder(name,name,ca.public_key()).add_extension(x509.BasicConstraints(ca=True,path_length=0),critical=True).sign(ca,hashes.SHA256())
        cert=builder(server,name,leaf.public_key()).add_extension(x509.SubjectAlternativeName([x509.DNSName("localhost")]),critical=False).sign(ca,hashes.SHA256())
        p=Path(cls.temp.name)
        (p/"ca.pem").write_bytes(root.public_bytes(serialization.Encoding.PEM))
        (p/"leaf.pem").write_bytes(cert.public_bytes(serialization.Encoding.PEM))
        (p/"key.pem").write_bytes(leaf.private_bytes(serialization.Encoding.PEM,serialization.PrivateFormat.PKCS8,serialization.NoEncryption()))
        cls.ctx=ssl.create_default_context(cafile=str(p/"ca.pem"))
        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self,*a): pass
            def do_POST(self):
                state=self.server
                state.calls+=1
                data=json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                state.nonces.append(data["nonce"])
                try:
                    cls.key.public_key().verify(bytes.fromhex(data["signature"]),encode(["AIMB-CHECKPOINT-V1",data["transaction"],data["operation"],data["timestamp"],data["nonce"],data["value"]]))
                except Exception:
                    self.send_response(401);self.end_headers();return
                mode=state.mode
                if mode=="redirect":
                    self.send_response(302);self.send_header("Location","https://example.invalid/");self.end_headers();return
                if mode=="hold":
                    self.send_response(503);self.end_headers();return
                if self.path=="/advance":
                    if data["value"]["old"]!=state.value:
                        self.send_response(409);self.end_headers();return
                    state.value=data["value"]["next"]
                self.send_response(200)
                self.send_header("Content-Type","application/json")
                self.send_header("Cache-Control","public" if mode=="cache" else "no-store")
                if mode=="age": self.send_header("Age","12")
                self.end_headers()
                value=BASE if mode=="wrongvalue" else state.value
                nonce="0"*64 if mode=="nonce" else data["nonce"]
                body=encode({"nonce":nonce,"value":value})
                if mode=="duplicate":body=b'{"nonce":"duplicate",'+body[1:]
                self.wfile.write(body)
        cls.srv=http.server.ThreadingHTTPServer(("127.0.0.1",0),Handler)
        ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(p/"leaf.pem",p/"key.pem")
        cls.srv.socket=ctx.wrap_socket(cls.srv.socket,server_side=True)
        cls.origin="https://localhost:"+str(cls.srv.server_port)
        cls.thread=threading.Thread(target=cls.srv.serve_forever,daemon=True);cls.thread.start()
    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown();cls.srv.server_close();cls.thread.join();cls.temp.cleanup()
    def setUp(self):
        self.srv.mode="normal";self.srv.value=BASE;self.srv.calls=0;self.srv.nonces=[]
        self.c=CheckpointClient(self.origin,TX,self.key,context=self.ctx)
    def test_signed_read_cas_fresh_nonce(self):
        self.assertEqual(self.c.read(),BASE)
        self.assertEqual(self.c.advance(BASE,NEXT),NEXT)
        self.assertEqual(self.c.read(),NEXT)
        self.assertEqual(len(set(self.srv.nonces)),3)
        with self.assertRaises(Hold):self.c.advance(BASE,NEXT)
    def test_untrusted_certificate(self):
        with self.assertRaises(Hold):CheckpointClient(self.origin,TX,self.key).read()
    def test_hostname_mismatch(self):
        with self.assertRaises(Hold):CheckpointClient(self.origin.replace("localhost","127.0.0.1"),TX,self.key,context=self.ctx).read()
    def test_wrong_key(self):
        with self.assertRaises(Hold):CheckpointClient(self.origin,TX,ed25519.Ed25519PrivateKey.generate(),context=self.ctx).read()
    def test_bad_response_modes_no_retry(self):
        for mode in ("redirect","hold","cache","age","nonce","duplicate"):
            with self.subTest(mode=mode):
                self.srv.mode=mode
                before=self.srv.calls
                with self.assertRaises(Hold):self.c.read()
                self.assertEqual(self.srv.calls,before+1)
    def test_commit_ambiguous_response(self):
        self.srv.mode="wrongvalue"
        with self.assertRaises(Hold):self.c.advance(BASE,NEXT)
        self.assertEqual(self.srv.calls,1)
        self.assertEqual(self.srv.value,NEXT)
    def test_invalid_transition_no_io(self):
        with self.assertRaises(Hold):self.c.advance(BASE,{**NEXT,"count":2})
        self.assertEqual(self.srv.calls,0)
    def test_no_insecure_origin(self):
        with self.assertRaises(Hold):CheckpointClient("http://localhost",TX,self.key)
        with self.assertRaises(Hold):CheckpointClient(self.origin,TX,self.key,context=ssl._create_unverified_context())
if __name__=="__main__":unittest.main(verbosity=2)
