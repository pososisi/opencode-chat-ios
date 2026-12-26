#!/usr/bin/env python3
"""Offline protocol exercise. RSA-OAEP and the real worker run; only tg is fake.
No real accounts, phone numbers or Telegram API calls.
"""
from pathlib import Path
import base64, hashlib, json, os, re, subprocess, tempfile, time, uuid, zlib
root=Path(__file__).resolve().parent.parent
source=(root/'Gateway/telegram-login.py').read_text()
payload=(root/'Gateway/telegram-login.payload').read_text().strip()
assert zlib.decompress(base64.b64decode(payload)).decode()==source
wrapper="import sys,base64,zlib;src=zlib.decompress(base64.b64decode(sys.argv.pop(1))).decode();exec(src)"
fixture='''#!/usr/bin/env python3
import os,sys,time
from pathlib import Path
args=sys.argv[1:]
config=Path(args[args.index("--config")+1])
if "init" in args:
    assert os.environ.get("APP_ID")=="123456"
    assert os.environ.get("APP_HASH")=="a"*32
    config.write_text("app_id: 123456\\napp_hash: "+("a"*32))
    os.chmod(config,0o600)
elif "login" in args:
    print("Phone (international, e.g. +123456789): ",end="",file=sys.stderr,flush=True)
    phone=input()
    failures={"+10000000002":"API_ID_INVALID", "+10000000003":"PHONE_NUMBER_INVALID", "+10000000004":"dial tcp: i/o timeout", "+10000000005":"PHONE_NUMBER_FLOOD"}
    if phone in failures:
        print(failures[phone]+" private phone "+phone,file=sys.stderr,flush=True)
        sys.exit(1)
    if phone=="+10000000006": time.sleep(30)
    assert phone=="+10000000001"
    print("Code (sent via Telegram): ",end="",file=sys.stderr,flush=True)
    code=input()
    if code=="99999":
        print("PHONE_CODE_INVALID contains private data",file=sys.stderr,flush=True)
        sys.exit(1)
    assert code=="12345"
    print("2FA password: ",end="",file=sys.stderr,flush=True)
    assert input()=="fixture-password"
    print("private phone and account name")
elif "whoami" in args:
    print('{"schema":1,"data":{"phone":"10000000001","bot":false,"first_name":"private identity"}}')
else: sys.exit(3)
'''
with tempfile.TemporaryDirectory(prefix="opened-tg-signin-") as td:
    home=Path(td)
    env=dict(os.environ,HOME=td)
    bins=[]
    def setup(engine):
        base=home/'.local/share/openedchat/accounts'/engine/'telegram'
        base.mkdir(parents=True,mode=0o700)
        exe=base/'tg';exe.write_text(fixture);exe.chmod(0o700)
        bins.append(base)
        return base
    base=setup('opencode'); free=setup('opencode-free')
    # Test-only substitute the pinned binary digest; production has no override.
    fakehash=hashlib.sha256((base/'tg').read_bytes()).hexdigest()
    fixture_src=re.sub(r'"[a-f0-9]{64}"','"'+fakehash+'"',source)
    fixture_src=fixture_src.replace('PHASE_TIMEOUT=60','PHASE_TIMEOUT=2').replace('def worker(base,job,attempt):','telegram_reachable=lambda:False\n\ndef worker(base,job,attempt):')
    test_payload=base64.b64encode(zlib.compress(fixture_src.encode())).decode()
    def call(action,engine,attempt,*args):
        p=subprocess.run(['python3','-c',wrapper,test_payload,action,engine,attempt,*map(str,args)],
                         env=env,text=True,capture_output=True,check=True,timeout=35)
        assert p.stderr=="",p.stderr
        assert p.stdout.startswith("OPENED_TG_LOGIN="),p.stdout
        assert not any(secret in p.stdout for secret in ['fixture-password','private identity','private phone','+10000000001','+10000000002','+10000000003','+10000000004','+10000000005','+10000000006','a'*32])
        return json.loads(p.stdout.split('=',1)[1])
    def poll(engine,attempt,wanted):
        deadline=time.monotonic()+10
        while time.monotonic()<deadline:
            result=call('status',engine,attempt)
            if result['state']==wanted:return result
            if result['state'] in ['failed','expired','canceled','connected']:raise AssertionError(result)
            time.sleep(.15)
        raise AssertionError('timed out: '+str(result))
    def submit(engine,attempt,step,public,fields):
        pub=home/'pub.der';pub.write_bytes(base64.b64decode(public))
        clear=json.dumps(dict(fields,attempt=attempt,step=step)).encode()
        encrypted=subprocess.run(['openssl','pkeyutl','-encrypt','-pubin','-keyform','DER','-inkey',str(pub),
                                  '-pkeyopt','rsa_padding_mode:oaep','-pkeyopt','rsa_oaep_md:sha256','-pkeyopt','rsa_mgf1_md:sha256'],
                                 input=clear,capture_output=True,check=True).stdout
        assert len(encrypted)==384
        assert call('submit',engine,attempt,step,base64.b64encode(encrypted).decode())["state"]=="working"
        return base64.b64encode(encrypted).decode()
    form={'phone':'+10000000001','api_id':'123456','api_hash':'a'*32}
    try:
        attempt=uuid.uuid4().hex
        reply=call('launch','opencode',attempt)
        assert reply['state']=='form' and reply['needsConfig']
        assert call('launch','opencode',uuid.uuid4().hex)['state']=='busy'
        other=uuid.uuid4().hex
        assert call('launch','opencode-free',other)['state']=='form'
        assert call('cancel','opencode-free',other)['state']=='canceled'
        poll('opencode-free',other,'canceled')
        assert not (free/'gotd.cli.yaml').exists()
        public=reply['publicKey']
        submit('opencode',attempt,1,public,form)
        code=poll('opencode',attempt,'code'); assert code['step']==2
        submit('opencode',attempt,code['step'],public,{'value':'12345'})
        password=poll('opencode',attempt,'password'); assert password['step']==3
        sealed=submit('opencode',attempt,password['step'],public,{'value':'fixture-password'})
        poll('opencode',attempt,'connected')
        job=base/('.login-'+attempt)
        assert not (job/'key.pem').exists() and not list(job.glob('input-*'))
        assert (base/'gotd.cli.yaml').stat().st_mode & 0o777==0o600
        assert call('submit','opencode',attempt,3,sealed)['state']=='failed' # no replay
        assert not (free/'gotd.cli.yaml').exists()
        second=uuid.uuid4().hex
        reply=call('launch','opencode',second)
        assert reply['state']=='form' and not reply['needsConfig']
        submit('opencode',second,1,reply['publicKey'],{'phone':'+10000000001'})
        code=poll('opencode',second,'code')
        submit('opencode',second,code['step'],reply['publicKey'],{'value':'99999'})
        fail=poll('opencode',second,'failed'); assert fail['reason']=='code'
        assert not (base/('.login-'+second)/'key.pem').exists()
        # Failures before the code prompt expose only a fixed diagnosis.
        for index,reason in enumerate(('api','phone','network','flood','direct_network'),2):
            time.sleep(.2)
            failed=uuid.uuid4().hex
            reply=call('launch','opencode',failed)
            assert reply['state']=='form'
            submit('opencode',failed,1,reply['publicKey'],{'phone':'+1000000000'+str(index)})
            assert poll('opencode',failed,'failed')=={'state':'failed','step':1,'reason':reason}
            assert not (base/('.login-'+failed)/'key.pem').exists()
    finally:
        for b in bins:
            for job in b.glob('.login-*'):
                if (job/'key.pem').exists(): (job/'cancel').touch()
        time.sleep(.5)
print('Telegram encrypted phone login: form, code, 2FA, failure, cancellation, engine separation passed')
