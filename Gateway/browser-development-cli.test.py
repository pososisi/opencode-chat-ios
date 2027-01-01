"""Run actual shell templates with synthetic bytes and no network or browser."""
from pathlib import Path
import base64,hashlib,json,os,re,shlex,shutil,subprocess,tempfile
r=Path(__file__).resolve().parents[1]
s=(r/'Sources/Models/BrowserDevelopmentCLI.swift').read_text()
install=re.search(r'func installScript\(engine: String\) -> String \{[\s\S]*?return """\n([\s\S]*?)\n        """',s)[1]
probe=re.search(r'func probeScript\(engine: String\) -> String \{\s*"""\n([\s\S]*?)\n        """',s)[1]
verify_code=re.search(r'let code = "(.*)"',s)[1]
hash_code=re.search(r'let hashCheck = "(.*)"',s)[1]
real_node=shutil.which('node'); real_python=shutil.which('python3'); assert real_node and real_python
rows=[('playwright-cli','@playwright/cli','0.1.27','playwright-cli','playwright-cli.js','https://registry.npmjs.org/@playwright/cli/-/cli-0.1.27.tgz','sha512-DME+yOl1kdojXje+0sOSUUNaH+/tcRD2mfOCpvS1S0vgRf+UMuq4u8phMCUUNLcfEk/S1e+Ho47S8y4OUgFm5Q=='),('chrome-devtools','chrome-devtools-mcp','1.17.0','chrome-devtools','./out/Default/gen/src/bin/chrome-devtools.js','https://registry.npmjs.org/chrome-devtools-mcp/-/chrome-devtools-mcp-1.17.0.tgz','sha512-ak40ip3Q5hp9U45Dta4nKM1rmG1PhKO66JoQvR1jCdfqK8m/HWPxEhXC9LZT4VVenAUkNjkfnYCjrisX53rHPg==')]
for slug,package,version,entry,bin_path,url,pin in rows:
    for item in (slug,package,version,bin_path,url,pin): assert item in s,item
    with tempfile.TemporaryDirectory(prefix='opened-browser-cli-fixture-') as tmp:
        tmp=Path(tmp); fake=tmp/'bin';fake.mkdir(); body=b'only synthetic tarball bytes'; fixture_hash='sha512-'+base64.b64encode(hashlib.sha512(body).digest()).decode(); calls=tmp/'npm-called'; launches=tmp/'browser-called'
        def write(name,body):
            path=fake/name;path.write_text(body);path.chmod(0o755)
        write('uname','#!/bin/sh\necho Linux\n')
        # Pretend compatible Node for the fixture; real JS for actual hash and package metadata.
        write('node','#!/bin/sh\nif [ "$(basename "$1")" = npm ]; then exec "$@"; fi\ncase "$2" in *process.versions.node*) exit 0;; esac\nexec '+shlex.quote(real_node)+' "$@"\n')
        write('curl', '#!'+real_python+'\nimport sys\nfrom pathlib import Path\na=sys.argv[1:]\nassert a[-1]=='+repr(url)+'\nassert "--proto" in a and a[a.index("--proto")+1]=="=https"\nPath(a[a.index("--output")+1]).write_bytes('+repr(body)+')\n')
        fake_npm='#!'+real_python+'\nimport sys,json,os\nfrom pathlib import Path\na=sys.argv[1:]\nassert set(["--ignore-scripts","--no-audit","--no-fund","--no-save","--package-lock=false"]).issubset(a)\nassert a[a.index("--registry")+1]=="https://registry.npmjs.org"\nassert a[a.index("--userconfig")+1]!=a[a.index("--globalconfig")+1]\nassert Path(a[a.index("--userconfig")+1]).read_bytes()==Path(a[a.index("--globalconfig")+1]).read_bytes()==b""\nassert "NODE_OPTIONS" not in os.environ and "NPM_TOKEN" not in os.environ\nprefix=Path(a[a.index("--prefix")+1]);root=prefix/"node_modules";p=root/'+repr(package)+';p.mkdir(parents=True)\nmeta={"name":'+repr(package)+',"version":'+repr(version)+',"bin":{'+repr(entry)+':'+repr(bin_path)+'}}\n(p/"package.json").write_text(json.dumps(meta));exe=p/'+repr(bin_path)+';exe.parent.mkdir(parents=True,exist_ok=True)\nexe.write_text('+repr('#!/bin/sh\ntouch '+str(launches)+'\nexit 71\n')+');exe.chmod(0o755)\n(root/".bin").mkdir();(root/".bin"/'+repr(entry)+').symlink_to(os.path.relpath(exe,root/".bin"))\nPath('+repr(str(calls))+').write_text("approved synthetic npm")\n'
        write('npm',fake_npm)
        write('python3','#!/bin/sh\nset -eu\n[ "$1" = -I ]; shift; if [ "$(basename "$1")" = host-profile.py ]; then shift; case "$1" in field) echo Linux;; node) command -v node; command -v npm; command -v npm;; esac; exit; fi; [ "$(basename "$1")" = integration-isolator.py ]; shift\nif [ "$1" = status ]; then echo OPENED_INTEGRATION_INSTALLED=0; echo OPENED_ISOLATION=network-shared; exit 0; fi\n[ "$1" = stage ]; shift 6; unset NODE_OPTIONS NODE_PATH NPM_TOKEN; exec "$@"\n')

        q=shlex.quote
        target=f'.local/share/openedchat/browser-development/{slug}'
        def render(source,integrity):
            marker=f'{package}@{version} {integrity}'
            verified='env -u NODE_OPTIONS -u NODE_PATH "$node_path" -e ' +q(verify_code)+' "$target" '+' '.join(map(q,[package,version,entry,bin_path]))
            repl={r'\(engine)':'codex',r'\(profileKind)':('playwright' if slug=='playwright-cli' else 'chrome'),r'\(relativeRoot)':target,r'\(rawValue)':slug,r'\(q(nodeCheck))':q('process.versions.node'),r'\(q(marker))':q(marker),r'\(verify)':verified,r'\(q(hashCheck))':q(hash_code),r'\(q(tarball))':q(url),r'\(q(integrity))':q(integrity)}
            for key,value in repl.items():source=source.replace(key,value)
            assert r'\(' not in source,source
            return source.replace(r'\\n',r'\n').replace('/usr/bin/python3','python3')
        def run(source,home,integrity=fixture_hash):
            home.mkdir(exist_ok=True); command=render(source,integrity); env=dict(os.environ,HOME=str(home),PATH=str(fake)+':'+os.environ['PATH'],NPM_TOKEN='synthetic-secret',NODE_OPTIONS='--bad-fixture')
            subprocess.run(['sh','-n','-c',command],check=True,env=env)
            return subprocess.run(['sh','-c',command],env=env,text=True,capture_output=True)
        bad=run(install,tmp/'bad',pin); assert bad.returncode!=0 and not calls.exists() and not (tmp/'bad'/target/'.opened-ready').exists(),bad.stdout+bad.stderr
        home=tmp/'good'; before=run(probe,home);assert 'OPENED_BROWSER_CLI_PROBE_OK' in before.stdout and 'OPENED_BROWSER_CLI_INSTALLED=1' not in before.stdout
        good=run(install,home);assert good.returncode==0 and 'OPENED_BROWSER_CLI_INSTALLED=1' in good.stdout,good.stdout+good.stderr
        assert calls.exists() and not launches.exists();assert 'OPENED_BROWSER_CLI_INSTALLED=1' in run(probe,home).stdout
        again=run(install,home);assert again.returncode==0 and not launches.exists(),again.stdout+again.stderr
        unexpected=tmp/'unmanaged'/target;unexpected.mkdir(parents=True);(unexpected/'keep').write_text('fixture')
        reject=run(install,tmp/'unmanaged');assert reject.returncode!=0 and (unexpected/'keep').read_text()=='fixture'
        assert not launches.exists()
print('Browser development CLI: both staged package installs, hash rejection before npm, owner-marker refusal, no browser invocation')
