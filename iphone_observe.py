"""在支持 Python 3 标准库和回环 TCP 的 iPhone 环境中运行。默认只观察。"""
import contextlib, select, socket, struct, time
REPLY_1_0 = False  # 对照测试时可改为 True，仅回复明确的 1.0 版本请求
GROUPS = ((7210,8210,9210,9211,9212,9310),(7240,8240,9240,9241,9242,9340),
          (7200,8200,9200,9201,9202,9300))

def observe(seconds=90, groups=GROUPS, log=print, ready=None, reply=False):
    with contextlib.ExitStack() as stack:
        listeners={}; commands={}; peers=[]
        for group in groups:
            for i,port in enumerate(group):
                s=stack.enter_context(socket.socket())
                try:
                    s.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1)
                    s.bind(('127.0.0.1',port)); s.listen(2)
                    listeners[s]=(port,i)
                except OSError:
                    log('无法监听 %s，可能被占用或环境限制'%port)
                    s.close()
        if not listeners: log('没有可用监听通道'); return
        log('已监听 %s 路，%s 秒内请连接 USB，保持本脚本在前台。'%(len(listeners),seconds))
        if ready: ready.set()
        end=time.monotonic()+seconds
        while time.monotonic()<end and len(peers)<72:
            pending=select.select(list(listeners)+list(commands),[],[],0.2)[0]
            for s in pending:
                if s in listeners:
                    conn,_=s.accept(); peers.append(stack.enter_context(conn))
                    port,i=listeners[s]; log('%d  收到连接 · %s'%(port,('命令','视频','音频','播报','语音','触控')[i]))
                    if i==0: commands[conn]=(port,b'')
                else:
                    port,data=commands[s]
                    try: part=s.recv(12-len(data))
                    except OSError: part=b''
                    if not part: del commands[s]; continue
                    data+=part; commands[s]=(port,data)
                    if len(data)<8: continue
                    size,_,kind=struct.unpack('>HHI',data[:8])
                    if kind==0x18001 and size==4 and len(data)<12: continue
                    log('%d  首条命令 0x%08X，声明长度 %d'%(port,kind,size))
                    if kind==0x18001:
                        if size==4 and data[8:]==bytes.fromhex('08 01 10 00'):
                            log('收到 CarLife 1.0 版本请求')
                            if reply:
                                try:
                                    s.sendall(bytes.fromhex('00 02 00 00 00 01 00 02 08 01'))
                                    log('已发送 1.0 版本匹配回应，停止在版本阶段')
                                except OSError: log('发送版本回应失败')
                        else: log('收到 CarLife 版本请求，版本值未解析')
                    del commands[s]
        log('结束，共 %d 次连接。此脚本不会投屏。'%len(peers))

if __name__=='__main__': observe(reply=REPLY_1_0)
