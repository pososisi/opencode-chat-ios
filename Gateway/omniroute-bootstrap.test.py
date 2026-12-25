"""Exercise the actual embedded bootstrap/management script against a local fake router.
No real upstream provider keys or requests are used.
"""
import json, os, pathlib, signal, socket, subprocess, tempfile, uuid

src = (pathlib.Path(__file__).resolve().parents[1] / "Sources/Network/OmniRouteBootstrap.swift").read_text()
script = src.split('static let script = #"""', 1)[1].split('"""#', 1)[0]
with socket.socket() as sock:
    sock.bind(("127.0.0.1", 0))
    port = sock.getsockname()[1]
script = script.replace("127.0.0.1:20128", f"127.0.0.1:{port}").replace("port = 20128", f"port = {port}")
fake = r'''
const fs=require("fs"), http=require("http"), path=require("path");
const state=process.env.DATA_DIR, db=path.join(state,"fake-db.json");
let data=fs.existsSync(db)?JSON.parse(fs.readFileSync(db)):{keys:0,accounts:[],combos:[]};
function save(){fs.writeFileSync(db,JSON.stringify(data),{mode:0o600})}
const admin=process.env.INITIAL_PASSWORD, inference="mock-inference-key";
http.createServer(async(req,res)=>{
  let raw="";for await(const chunk of req)raw+=chunk;
  let body=raw?JSON.parse(raw):{};
  const url=new URL(req.url,"http://127.0.0.1");
  function send(code,value){res.writeHead(code,{"Content-Type":"application/json"});res.end(JSON.stringify(value))}
  if(url.pathname==="/api/settings/require-login")return send(200,{required:true});
  if(url.pathname==="/api/auth/login"){
    if(body.password!==admin)return send(401,{error:"bad password"});
    res.setHeader("Set-Cookie","auth_token=fake-session; HttpOnly; Path=/");return send(200,{success:true});
  }
  if(url.pathname==="/v1/models"){
    if(req.headers.authorization!=="Bearer "+inference)return send(401,{error:"bad key"});
    return send(200,{data:data.accounts.length?[{id:"groq/free-test",pricing:{prompt:"0",completion:"0"}},{id:"groq/paid",pricing:{prompt:"1",completion:"1"}},{id:"other/free",pricing:{prompt:"0",completion:"0"}}]:[]})
  }
  if(req.headers.cookie!=="auth_token=fake-session")return send(403,{error:"bad session"});
  if(url.pathname==="/api/keys"){
    data.keys++;save();return send(201,{key:inference,id:"mock"});
  }
  if(url.pathname==="/api/providers"&&req.method==="GET")return send(200,{connections:data.accounts});
  if(url.pathname==="/api/providers"&&req.method==="POST"){
    if(body.provider!=="groq"||body.apiKey!=="fake-provider-key"||body.allowOverwrite!==false)return send(400,{error:"bad input"});
    let c={id:"test-account",provider:body.provider,name:body.name,isActive:true,testStatus:"active",apiKey:body.apiKey};
    data.accounts.push(c);save();return send(201,{connection:c});
  }
  if(url.pathname==="/api/providers/test-account"&&req.method==="DELETE"){data.accounts=[];save();return send(200,{success:true});}
  if(url.pathname==="/api/combos"&&req.method==="GET")return send(200,{combos:data.combos});
  if(url.pathname==="/api/combos"&&req.method==="POST"){
    if(body.strategy!=="fill-first"||body.models.join()!=="groq/free-test")return send(400,{error:"incorrect model filter"});
    data.combos.push({...body,id:"combo"});save();return send(201,{id:"combo",...body});
  }
  send(404,{error:"missing"});
}).listen(Number(process.env.PORT),"127.0.0.1",()=>fs.writeFileSync(path.join(state,"fake-pid"),String(process.pid),{mode:0o600}));
'''
with tempfile.TemporaryDirectory() as home:
    root=pathlib.Path(home)/".opened-chat"; root.mkdir(mode=0o700)
    state=root/"omniroute-data"
    binary=root/"omniroute/node_modules/.bin/omniroute"
    binary.parent.mkdir(parents=True)
    fakefile=root/"fake.cjs";fakefile.write_text(fake)
    binary.write_text('#!/bin/sh\nnode '+str(fakefile)+' </dev/null >/dev/null 2>&1 &\nexit 0\n')
    binary.chmod(0o700)
    env={**os.environ,"HOME":home}
    def run(*args, expect=True):
        r=subprocess.run(["node","-e",script,*args],env=env,capture_output=True,text=True,timeout=35)
        assert (r.returncode==0)==expect,(r.returncode,r.stdout,r.stderr)
        assert "fake-provider-key" not in r.stdout+r.stderr
        assert "mock-inference-key" not in r.stdout+r.stderr
        return r.stdout
    try:
        first=run()
        assert pathlib.Path(first)==state/"opened-client.json"
        assert (state/"opened-client.json").stat().st_mode & 0o777 == 0o600
        assert run()==first
        assert json.loads((state/"fake-db.json").read_text())["keys"]==1
        assert json.loads(run("list"))==[]
        token=str(uuid.uuid4()); staging=state/("opened-input-"+token)
        staging.write_text("fake-provider-key"); staging.chmod(0o600)
        receipt=json.loads(run("add","groq",token))
        assert not staging.exists() and receipt["active"] and receipt["provider"]=="groq"
        assert "apiKey" not in receipt and len(json.loads(run("list")))==1
        assert run("fill")=="OK"
        assert run("delete","test-account")=="OK" and json.loads(run("list"))==[]
        run("fill",expect=False)
    finally:
        try: os.kill(int((state/"fake-pid").read_text()),signal.SIGTERM)
        except (OSError,ValueError): pass
print("OmniRoute bootstrap: generated private key, idempotent restart, redacted provider list, staged key add/delete, free-only fill-first")
