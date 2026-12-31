"""H6Link. 仅测试本机 USB 所接设备的三种固定 CarLife 通道配置。"""
import contextlib, plistlib, socket, struct, time
from pathlib import Path
from datetime import datetime

MUX = ('127.0.0.1', 27015)
GROUPS = [(7210,8210,9210,9211,9212,9310), (7240,8240,9240,9241,9242,9340),
          (7200,8200,9200,9201,9202,9300)]
# 7240 组已通过百度 CarLife 实测。另两组仅作候选。
VERSION = bytes.fromhex('00 04 00 00 00 01 80 01 08 01 10 00')

class Problem(Exception): pass

def readn(s, n):
    buf = bytearray()
    end = time.monotonic() + 2.5
    while len(buf) < n:
        left = end - time.monotonic()
        if left <= 0: raise TimeoutError()
        s.settimeout(left)
        data = s.recv(n-len(buf))
        if not data: raise ConnectionAbortedError()
        buf.extend(data)
    return bytes(buf)

def rpc(s, op, **kwargs):
    data = plistlib.dumps(dict(MessageType=op, ProgName='H6Link', ClientVersionString='H6Link 0.1',
                               kLibUSBMuxVersion=3, **kwargs))
    s.sendall(struct.pack('<4I',len(data)+16,1,8,1)+data)
    size,version,kind,tag = struct.unpack('<4I',readn(s,16))
    if (version,kind,tag)!=(1,8,1) or not 16 < size <= 2097152:
        raise Problem('苹果服务返回的消息头无法识别')
    try: reply=plistlib.loads(readn(s,size-16))
    except (plistlib.InvalidFileException,ValueError): raise Problem('苹果服务返回格式异常')
    if not isinstance(reply,dict): raise Problem('苹果服务未返回字典')
    return reply

def devices():
    try:
        with socket.create_connection(MUX,2) as s: reply=rpc(s,'ListDevices')
    except OSError: raise Problem('无法读取本机苹果设备服务，请确认 Apple Mobile Device Service 已运行。')
    if 'DeviceList' not in reply: raise Problem('苹果服务不支持此设备列表请求')
    return [entry['DeviceID'] for entry in reply['DeviceList']
            if entry.get('Properties',{}).get('ConnectionType')=='USB' and 'DeviceID' in entry]

def connect(device, port):
    s=socket.create_connection(MUX,2)
    try:
        code=rpc(s,'Connect',DeviceID=device,PortNumber=socket.htons(port)).get('Number')
        if code != 0:
            raise Problem({2:'设备已断开',3:'连接被拒绝'}.get(code,'苹果服务错误 '+str(code)))
        return s
    except BaseException:
        s.close()
        raise

def version_check(s):
    s.sendall(VERSION)
    size,_,kind=struct.unpack('>HHI',readn(s,8))
    if kind != 0x10002: return '首条回复类型 0x%08X，未判定版本'%kind
    if not 2 <= size <= 256: return '版本响应长度不符'
    body=readn(s,size)
    return {bytes([8,1]):'收到 CarLife 版本匹配回应',bytes([8,2]):'收到 CarLife 版本不匹配回应'}.get(body,'收到版本回应，内容未识别')

def check(group, device, active):
    stage='命令'
    with contextlib.ExitStack() as stack:
        try:
            cmd=stack.enter_context(connect(device,group[0]))
            if not active: return '命令通道已接通，未发版本请求'
            for stage,port in zip(('视频','音频','播报','语音','触控'),group[1:]):
                stack.enter_context(connect(device,port))
            stage='版本请求'
            return '六路已接通，'+version_check(cmd)
        except Problem as e: why=str(e)
        except TimeoutError: why='超时'
        except OSError: why='连接中断'
        return ('命令已通，' if stage!='命令' else '')+stage+' · '+why

def run(active,extra=False):
    ids=devices()
    if not ids: raise Problem('未识别到 USB 设备。请解锁 iPhone，用数据线直连这台电脑，再试一次。')
    if len(ids)!=1: raise Problem('检测到多台苹果 USB 设备，请只保留待测 iPhone。')
    chosen=[GROUPS[1],GROUPS[0],GROUPS[2]] if extra else [GROUPS[1]]
    return [str(g[0])+'   '+check(g,ids[0],active) for g in chosen]

def ui():
    import tkinter as tk
    from tkinter import ttk, messagebox
    from tkinter.scrolledtext import ScrolledText
    import threading, queue
    root=tk.Tk()
    root.title('H6Link  0.1   |   CarLife USB 对照测试')
    root.configure(bg='#f2f5f8'); root.minsize(680,540)
    root.option_add('*Font',('Microsoft YaHei UI',10))
    def label(line,**opts):
        tk.Label(root,text=line,bg='#f2f5f8',fg='#16344a',anchor='w',**opts).pack(fill='x',padx=24,pady=4)
    label('H6Link    /    USB 对照测试',font=('Microsoft YaHei UI',17,'bold'),pady=7)
    label('将 iPhone 直连电脑并解锁。每次只打开一个待测 App，保持前台。')
    label('按顺序点击下方按钮。按钮只记录测试场景，无法识别手机上实际运行的 App。')
    row=tk.Frame(root,bg='#f2f5f8'); row.pack(fill='x',padx=22,pady=10)
    active=tk.BooleanVar(value=True)
    opt=ttk.Checkbutton(root,text='按 7240 组连齐六路并请求 CarLife 1.0 版本（“全部退出”只测连接）',variable=active)
    opt.pack(anchor='w',padx=24)
    extra=tk.BooleanVar(value=False)
    opt2=ttk.Checkbutton(root,text='附加检查 7210 和 7200 两组候选端口（默认关闭）',variable=extra)
    opt2.pack(anchor='w',padx=24)
    status=tk.StringVar(value='准备就绪。同一 App 再次测试前请彻底退出并重开。')
    tk.Label(root,textvariable=status,bg='#f2f5f8',anchor='w',fg='#066c63',wraplength=650,justify='left').pack(fill='x',padx=24,pady=9)
    box=ScrolledText(root,width=80,height=13,bg='white',fg='#17374b',padx=12,pady=9,relief='flat',state='disabled')
    box.pack(fill='both',expand=True,padx=24)
    label('版本匹配只说明手机响应了电脑的请求，仍需实车验证。')
    jobs=queue.Queue(); buttons=[]
    def save():
        name='H6Link-'+datetime.now().strftime('%Y%m%d-%H%M%S-%f')+'.txt'
        try: Path(__file__).with_name(name).write_text('H6Link 0.1 | Windows USB 对照测试，仅为候选端口结果\n'+box.get('1.0','end'),encoding='utf-8-sig')
        except OSError: messagebox.showerror('保存失败','请将文件夹解压至可写目录后再运行。'); return
        status.set('已保存到程序所在目录  '+name)
    out=ttk.Button(root,text='保存本次对照记录',command=save,state='disabled'); out.pack(anchor='e',padx=24,pady=10)
    def start(name):
        more=extra.get()
        send=active.get() and name!='全部退出'
        status.set('正在读取 USB 设备和候选通道，请保持手机解锁…')
        for b in buttons+[opt,opt2,out]: b.configure(state='disabled')
        def worker():
            try: lines=run(send,more)
            except Problem as e: lines=[str(e)]
            except Exception as e: lines=['运行异常  '+type(e).__name__]
            jobs.put([time.strftime('%H:%M:%S')+'    '+name+'    '+('版本请求' if send else '只测连接')]+lines)
        threading.Thread(target=worker,daemon=True).start()
        root.after(100,finish)
    def finish():
        try: result=jobs.get_nowait()
        except queue.Empty: root.after(100,finish); return
        box.configure(state='normal'); box.insert('end','\n'.join(result)+'\n\n'); box.see('end'); box.configure(state='disabled')
        for b in buttons+[opt,opt2,out]: b.configure(state='normal')
        status.set('本轮结束。退出手机上的当前 App，再打开下一个待测 App。')
    for i,name in enumerate(('全部退出','百度 CarLife','CarMode','CRelay','自研脚本'),1):
        b=ttk.Button(row,text=str(i)+'  '+name,command=lambda n=name:start(n)); b.pack(side='left',padx=2,expand=True,fill='x'); buttons.append(b)
    root.mainloop()

if __name__=='__main__': ui()
