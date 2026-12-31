"""Offline tests. No phone or Apple service required."""
import socket, threading, unittest, struct, plistlib, time
from unittest.mock import patch
import h6link as h
from iphone_observe import observe

class USBTests(unittest.TestCase):
    def mux(self, reply, action):
        a,b=socket.socketpair()
        with a,b:
            payload=plistlib.dumps(reply)
            b.sendall(struct.pack('<4I',len(payload)+16,1,8,1)+payload)
            with patch('h6link.socket.create_connection',return_value=a): action()
            n,*rest=struct.unpack('<4I',h.readn(b,16))
            self.assertEqual(rest,[1,8,1]); return plistlib.loads(h.readn(b,n-16))
    def test_devices(self):
        devs=[dict(DeviceID=i,Properties=dict(ConnectionType=t)) for i,t in enumerate(['Network','USB'])]
        req=self.mux({'DeviceList':devs},lambda:self.assertEqual(h.devices(),[1]))
        self.assertEqual(req['MessageType'],'ListDevices')
    def test_connect(self):
        req=self.mux(dict(Number=0),lambda:h.connect(4,7210))
        self.assertEqual(req['PortNumber'],socket.htons(7210)); self.assertEqual(req['DeviceID'],4)
    def test_refusal(self):
        with self.assertRaisesRegex(h.Problem,'被拒绝'): self.mux(dict(Number=3),lambda:h.connect(4,7210))
    def test_version(self):
        for value,expected in [(1,'版本匹配'),(2,'不匹配'),(3,'未识别')]:
            a,b=socket.socketpair()
            with a,b:
                b.sendall(struct.pack('>HHIBB',2,0,0x10002,8,value))
                self.assertIn(expected,h.version_check(a)); self.assertEqual(h.readn(b,12),h.VERSION)
    def test_bad_header(self):
        a,b=socket.socketpair()
        with a,b:
            b.sendall(struct.pack('<4I',5,1,8,1))
            with self.assertRaises(h.Problem): h.rpc(a,'ListDevices')
    def test_require_one(self):
        for ids in [[],[1,2]]:
            with patch('h6link.devices',return_value=ids),self.assertRaises(h.Problem): h.run(False)
    def test_six_channels(self):
        seen=[]; peers=[]
        def mock_open(device,port):
            seen.append(port); a,b=socket.socketpair(); peers.append(b); self.addCleanup(b.close)
            if len(seen)==1: b.sendall(bytes.fromhex('00020000000100020801'))
            return a
        with patch('h6link.connect',mock_open):
            self.assertIn('版本匹配',h.check(h.GROUPS[0],1,True)); self.assertEqual(seen,list(h.GROUPS[0]))
        self.assertEqual(h.readn(peers[0],12),h.VERSION)
    def test_mobile_reply(self):
        with socket.socket() as test:
            test.bind(('127.0.0.1',0)); port=test.getsockname()[1]
        log=[]; ready=threading.Event()
        t=threading.Thread(target=observe,args=(0.7,[(port,)],log.append,ready,True)); t.start()
        self.assertTrue(ready.wait(2))
        with socket.create_connection(('127.0.0.1',port),1) as s:
            self.assertIn('版本匹配',h.version_check(s))
        t.join(2); self.assertFalse(t.is_alive())
    def test_mobile(self):
        with socket.socket() as test:
            test.bind(('127.0.0.1',0)); port=test.getsockname()[1]
        log=[]; ready=threading.Event()
        t=threading.Thread(target=observe,args=(0.7,[(port,)],log.append,ready)); t.start()
        self.assertTrue(ready.wait(2))
        with socket.create_connection(('127.0.0.1',port),1) as s:
            s.sendall(h.VERSION[:8]); time.sleep(0.03); s.sendall(h.VERSION[8:])
        t.join(2); self.assertIn('收到 CarLife 1.0 版本请求',log)

if __name__=='__main__': unittest.main()
