"""Owner-driven phone login for the pinned Telegram CLI.
The client sends RSA-OAEP encrypted one-time input through a short shell job.
No CLI output, passwords, OTPs or account identity are returned to the client log.
"""
import base64, fcntl, hashlib, json, os, re, select, shutil, stat, subprocess, sys, time, zlib, tempfile, socket, concurrent.futures
from pathlib import Path

ENGINES = ("opencode", "opencode-free", "codex", "claude", "hermes", "ensemble")
HASHES = {"x86_64":"2896bb1146396e680c0268700dc122b1860316958a0bd64aaf8e100b36e379c9",
          "aarch64":"84528147849cc03269608903fffd076d027035707f965f4bb54dcafedc67098c",
          "arm64":"84528147849cc03269608903fffd076d027035707f965f4bb54dcafedc67098c"}
WRAPPER = "import sys,base64,zlib;src=zlib.decompress(base64.b64decode(sys.argv.pop(1))).decode();exec(src)"
PHASE_TIMEOUT=60
# Direct TCP reachability to the pinned gotd/td v0.165.0 production DCs.
# Only run during a stalled, owner-initiated login; never send credentials.
def telegram_reachable():
    hosts=("149.154.175.52","149.154.167.41","149.154.175.100","149.154.167.91","91.108.56.191",
           "2001:0b28:f23d:f001::a","2001:067c:04e8:f002::a")
    def connect(host):
        try:
            with socket.create_connection((host,443),timeout=3): return True
        except OSError: return False
    with concurrent.futures.ThreadPoolExecutor(max_workers=len(hosts)) as pool:
        return any(list(pool.map(connect,hosts)))
os.umask(0o077)

def proc(args, **kw):
    return subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                          stderr=subprocess.DEVNULL, timeout=25, **kw)

def output(obj):
    print("OPENED_TG_LOGIN="+json.dumps(obj,separators=(",",":")),flush=True)

def secure(path, directory=False):
    info=path.lstat()
    return (stat.S_ISDIR(info.st_mode) if directory else stat.S_ISREG(info.st_mode)) and info.st_uid==os.getuid() and info.st_mode & 0o077==0

def verify(base):
    if base.resolve()!=base or not secure(base,True): raise ValueError()
    binary=base/"tg"
    if not secure(binary) or not os.access(binary,os.X_OK): raise ValueError()
    if hashlib.sha256(binary.read_bytes()).hexdigest()!=HASHES.get(os.uname().machine): raise ValueError()
    config=base/"gotd.cli.yaml"
    if (config.exists() or config.is_symlink()) and not secure(config): raise ValueError()

def atomic(path, data):
    tmp=path.with_name(path.name+".tmp")
    fd=os.open(tmp,os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW,0o600)
    try:
        with os.fdopen(fd,"wb") as f: f.write(data)
        os.replace(tmp,path)
    finally:
        tmp.unlink(missing_ok=True)

def set_state(job,state,step=0,reason=None):
    data={"state":state,"step":step}
    if reason: data["reason"]=reason
    atomic(job/"state",json.dumps(data).encode())

def get_state(job):
    data=json.loads((job/"state").read_text())
    state=data.get("state"); step=data.get("step"); reason=data.get("reason")
    if state not in ("form","working","code","password","connected","failed","expired","canceled") or type(step)!=int or not 0<=step<=100:
        raise ValueError()
    result={"state":state,"step":step}
    if reason in ("login","code","password","flood","setup","existing","decrypt","config","api","phone","blocked","delivery","network","direct_network","response_timeout","verify","cli"): result["reason"]=reason
    return result

def clean_env():
    return {"HOME":str(Path.home()),"PATH":os.environ.get("PATH","/usr/bin:/bin"),"LANG":"C.UTF-8"}

def worker(base,job,attempt):
    deadline=time.monotonic()+300
    child=None
    step=0
    terminal="failed"
    reason="setup"
    # Return fixed categories only, never raw Telegram/CLI output or phone data.
    errors=(("flood",(b"FLOOD_WAIT",b"PHONE_NUMBER_FLOOD",b"PHONE_PASSWORD_FLOOD")),
            ("api",(b"API_ID_INVALID",b"API_ID_PUBLISHED_FLOOD",b"APP_ID_INVALID")),
            ("blocked",(b"PHONE_NUMBER_BANNED",b"PHONE_NUMBER_APP_SIGNUP_FORBIDDEN")),
            ("phone",(b"PHONE_NUMBER_INVALID",b"PHONE_NUMBER_UNOCCUPIED")),
            ("delivery",(b"SEND_CODE_UNAVAILABLE",b"AUTH_RESTART",b"UPDATE_APP_TO_LOGIN")),
            ("code",(b"PHONE_CODE_INVALID",b"PHONE_CODE_EXPIRED",b"PHONE_CODE_EMPTY",b"PHONE_HASH_EXPIRED")),
            ("password",(b"PASSWORD_HASH_INVALID",)),
            ("network",(b"CONNECTION REFUSED",b"I/O TIMEOUT",b"NO ROUTE TO HOST",b"NETWORK IS UNREACHABLE",b"CONTEXT DEADLINE EXCEEDED",b"TLS HANDSHAKE TIMEOUT")))
    def check():
        if (job/"cancel").exists(): raise InterruptedError()
        if time.monotonic()>deadline: raise TimeoutError()
    def ask(state):
        nonlocal step,reason
        step+=1
        set_state(job,state,step)
        msg=job/("input-"+str(step))
        while not msg.exists():
            check()
            if child is not None and child.poll() is not None: raise ValueError()
            time.sleep(.15)
        check()
        set_state(job,"working",step)
        reason="decrypt"
        if not secure(msg): raise ValueError()
        blob=msg.read_bytes(); msg.unlink()
        p=subprocess.run(["openssl","pkeyutl","-decrypt","-inkey",str(job/"key.pem"),
                          "-pkeyopt","rsa_padding_mode:oaep","-pkeyopt","rsa_oaep_md:sha256","-pkeyopt","rsa_mgf1_md:sha256"],
                         input=blob,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=5,check=True)
        d=json.loads(p.stdout)
        if d.get("attempt")!=attempt or d.get("step")!=step: raise ValueError()
        return d

    try:
        args=[str(base/"tg"),"--config",str(base/"gotd.cli.yaml"),"--account","default"]
        form=ask("form")
        phone=form.get("phone","")
        reason="phone"
        if not re.fullmatch(r"\+[1-9][0-9]{6,14}",phone): raise ValueError()
        intended_phone=phone.lstrip("+")
        config=base/"gotd.cli.yaml"
        reason="config"
        if not config.exists():
            api_id=str(form.get("api_id","")); api_hash=form.get("api_hash","")
            reason="api"
            if not re.fullmatch(r"[1-9][0-9]{0,9}",api_id) or not re.fullmatch(r"[0-9a-fA-F]{32}",api_hash): raise ValueError()
            reason="config"
            if proc(args+["init"],env=dict(clean_env(),APP_ID=api_id,APP_HASH=api_hash)).returncode: raise ValueError()
        if not secure(config): raise ValueError()
        form.clear()
        api_id=api_hash=""
        reason="cli"
        child=subprocess.Popen(args+["login","--phone="],stdin=subprocess.PIPE,stdout=subprocess.DEVNULL,
                               stderr=subprocess.PIPE,env=clean_env(),start_new_session=True)
        buffer=b""
        phase_deadline=time.monotonic()+PHASE_TIMEOUT
        targets=(b"Phone (international, e.g. +123456789): ",b"Code (sent via Telegram): ",b"2FA password: ")
        while True:
            check()
            if time.monotonic()>phase_deadline:
                if reason not in ("flood","api","blocked","phone","network"):
                    reason="response_timeout" if telegram_reachable() else "direct_network"
                raise ValueError()
            readable,_,_=select.select([child.stderr],[],[],.25)
            if readable:
                chunk=os.read(child.stderr.fileno(),4096)
                if chunk:
                    buffer=(buffer+chunk)[-8192:]
                    upper=buffer.upper()
                    for category,tokens in errors:
                        if any(token in upper for token in tokens):
                            reason=category; break
                    for index,prompt in enumerate(targets):
                        if prompt not in buffer: continue
                        buffer=b""
                        if index==0:
                            value=phone; phone=""; reason="delivery"
                        else:
                            d=ask("code" if index==1 else "password")
                            value=d.get("value",""); d.clear()
                            reason="code" if index==1 else "password"
                            if index==1 and not re.fullmatch(r"[0-9]{4,10}",value): raise ValueError()
                            if index==2 and (not value or len(value.encode())>200 or "\n" in value or "\r" in value): raise ValueError()
                        child.stdin.write((value+"\n").encode()); child.stdin.flush(); value=""
                        phase_deadline=time.monotonic()+PHASE_TIMEOUT
                elif child.poll() is not None: break
            elif child.poll() is not None: break
        if child.wait()!=0: raise ValueError()
        check()
        # Confirm that this is the intended user, not a previously authorized
        # account. The identity is consumed privately and never returned.
        reason="verify"
        identity=subprocess.run(args+["whoami","--output","json"],stdin=subprocess.DEVNULL,
                                stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=25,env=clean_env(),check=True)
        account=json.loads(identity.stdout).get("data",{})
        if account.get("bot") is not False or str(account.get("phone","")).lstrip("+")!=intended_phone:
            reason="existing"; raise ValueError()
        terminal="connected"; reason=None
    except InterruptedError: terminal="canceled"; reason=None
    except TimeoutError: terminal="expired"; reason=None
    except Exception: pass
    finally:
        if child is not None and child.poll() is None:
            child.terminate()
            try: child.wait(timeout=2)
            except subprocess.TimeoutExpired: child.kill(); child.wait()
        for path in job.iterdir():
            if path.name=="key.pem" or path.name.startswith("input-") or path.name=="cancel":
                path.unlink(missing_ok=True)
        set_state(job,terminal,step,reason)

def main():
    action,engine,attempt=sys.argv[1:4]
    if engine not in ENGINES or not re.fullmatch(r"[a-f0-9]{32}",attempt): raise ValueError()
    base=Path.home()/".local/share/openedchat/accounts"/engine/"telegram"
    job=base/(".login-"+attempt)
    if action=="launch":
        if not shutil.which("openssl"): return output({"state":"unsupported","step":0})
        verify(base)
        lock=os.open(base/".login.lock",os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW|os.O_NONBLOCK,0o600)
        locked=os.fstat(lock)
        if not stat.S_ISREG(locked.st_mode) or locked.st_uid!=os.getuid() or locked.st_nlink!=1 or locked.st_mode&0o077:
            os.close(lock); return output({"state":"unsupported","step":0})
        try:
            fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError:
            os.close(lock); return output({"state":"busy","step":0})
        created=False
        try:
            # Old attempts contain no live keys because this engine lock is exclusive.
            for old in base.glob(".login-*"):
                if re.fullmatch(r"\.login-[a-f0-9]{32}",old.name) and not old.is_symlink() and secure(old,True):
                    if time.time()-old.stat().st_mtime>600: shutil.rmtree(old)
                    else:
                        (old/"key.pem").unlink(missing_ok=True)
                        for pending in old.glob("input-*"): pending.unlink(missing_ok=True)
            job.mkdir(mode=0o700)
            created=True
            subprocess.run(["openssl","genpkey","-algorithm","RSA","-pkeyopt","rsa_keygen_bits:3072","-out",str(job/"key.pem")],
                           stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=20,check=True)
            public=subprocess.check_output(["openssl","rsa","-in",str(job/"key.pem"),"-RSAPublicKey_out","-outform","DER"],
                                           stdin=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=5)
            set_state(job,"form",1)
            encoded=base64.b64encode(zlib.compress(src.encode())).decode()
            subprocess.Popen([sys.executable,"-c",WRAPPER,encoded,"worker",engine,attempt],
                             stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,
                             start_new_session=True,pass_fds=(lock,),env=clean_env())
            output({"state":"form","step":1,"publicKey":base64.b64encode(public).decode(),"needsConfig":not (base/"gotd.cli.yaml").exists()})
        except Exception:
            if created and job.exists() and not job.is_symlink(): shutil.rmtree(job)
            raise
        finally: os.close(lock)
    else:
        if not secure(base,True) or base.resolve()!=base or not secure(job,True): raise ValueError()
        if action=="worker": worker(base,job,attempt)
        elif action=="status": output(get_state(job))
        elif action=="cancel":
            fd=os.open(job/"cancel",os.O_CREAT|os.O_WRONLY|os.O_NOFOLLOW,0o600); os.close(fd)
            output({"state":"canceled","step":0})
        elif action=="submit":
            step=int(sys.argv[4]); status=get_state(job)
            if status["state"] not in ("form","code","password") or status["step"]!=step: raise ValueError()
            blob=base64.b64decode(sys.argv[5],validate=True)
            if len(blob)!=384 or not (job/"key.pem").exists(): raise ValueError()
            target=job/("input-"+str(step))
            fd,temp=tempfile.mkstemp(prefix="input-tmp-",dir=job)
            try:
                with os.fdopen(fd,"wb") as f: f.write(blob)
                os.link(temp,target)
            finally: Path(temp).unlink(missing_ok=True)
            output({"state":"working","step":step})
        else: raise ValueError()

try: main()
except Exception: output({"state":"failed","step":0,"reason":"setup"})
