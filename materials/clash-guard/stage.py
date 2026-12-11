from pathlib import Path
import copy, hashlib, ipaddress, os, re, subprocess, sys, yaml
from concurrent.futures import ThreadPoolExecutor

backup = Path(sys.argv[1])
base = backup / "config"
stage = backup / "candidate"
stage.mkdir(mode=0o700, exist_ok=True)

def load(path):
    return yaml.safe_load(path.read_bytes())

def dump(path, config):
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    path.write_text(yaml.safe_dump(config, allow_unicode=True, sort_keys=False))

meta = load(base / "profiles.yaml")
run = load(base / "clash-verge.yaml")
active = next(item for item in meta["items"] if item["uid"] == meta["current"])
subscription = base / "profiles" / active["file"]
def extension(role):
    uid = active["option"][role]
    assert sum((item.get("option") or {}).get(role) == uid for item in meta["items"]) == 1
    item = next(item for item in meta["items"] if item["uid"] == uid)
    assert Path(item["file"]).name == item["file"]
    return Path("profiles") / item["file"]

merge_path, rules_path, proxies_path = (extension(k) for k in ("merge","rules","proxies"))
proxies = load(base / proxies_path)
nodes = {n["name"]: n for n in run["proxies"]}
leaf, = [n for n in proxies["prepend"] if n.get("type") == "socks5"]
entry = leaf["dialer-proxy"]
assert nodes[entry]["type"] == "vmess" and "香港-实验线路 BGP" in entry
assert isinstance(ipaddress.ip_address(str(leaf["server"])), ipaddress.IPv4Address)
parts = [
    "香港-广东专线 BGP 2", "香港-广东专线 NeaRoute", "台湾-实验线路 NeaRoute",
    "香港-广东专线 HKT", "台湾-广东专线 NeaRoute", "香港-广东专线 GCore",
    "香港-广东专线 Akari", "香港-广东专线 BGP 1", "香港-广东专线 HKBN",
    "南极-广东专线 WARP", "台湾-广东专线 STUIX", "新加坡-实验线路 BGP",
    "新加坡-广东专线 BGP", "日本-广东专线 Akari", "日本-广东专线 BGP",
    "日本-实验线路 BGP", "马来西亚-广东专线 Shin", "日本-广东专线 GCore",
    "菲律宾-广东专线 KPC", "泰国-广东专线 Bangmod", "香港-直连线路 BGP",
    "印度-广东专线 GCore", "印度-广东专线 DOIN", "澳大利亚-广东专线 GCore",
    "澳大利亚-广东专线 VUAU", "美国-实验线路 BGP", "美国-广东专线 BGP 1",
    "美国-广东专线 BGP 2", "美国-广东专线 GCore", "香港-广东专线 HGC",
    "美国-广东专线 DAOport", "法国-广东专线 BGP", "韩国-广东专线 VUKR",
    "菲律宾-广东专线 Comfac", "德国-广东专线 BGP", "英国-广东专线 BGP",
    "加拿大-广东专线 BGP", "乌克兰-广东专线 Vik", "土耳其-广东专线 GCore",
    "英国-广东专线 Scaleblade", "土耳其-广东专线 Kapteyan", "巴西-广东专线 GCore 1",
    "巴西-广东专线 GCore 2", "尼日利亚-广东专线 Melbicom", "阿根廷-广东专线 DonWeb"
]
jump_nodes = [entry]
for part in parts:
    names = [n for n in nodes if n.endswith(part)]
    assert len(names) == 1, part
    jump_nodes.append(names[0])
assert len(set(jump_nodes)) == len(jump_nodes)
leaf["dialer-proxy"], leaf["udp"] = "跳板", False
cf = "https://1.1.1.1/dns-query#海外出口"
domestic_dns = ["223.5.5.5", "119.29.29.29"]
claude = ["claude.ai", "claude.com", "anthropic.com", "claudeusercontent.com", "claudemcpclient.com"]
domestic = ["bilibili.com", "bilivideo.com", "bilivideo.cn", "biliapi.com", "biliapi.net", "biliimg.com", "hdslb.com", "b23.tv", "weixin.qq.com", "wechat.com", "wechatpay.cn", "weixinbridge.com", "qpic.cn", "qlogo.cn", "servicewechat.com", "weixin.com"]
local4 = ["0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8", "169.254.0.0/16", "172.16.0.0/12", "192.168.0.0/16", "224.0.0.0/24", "239.0.0.0/8", "240.0.0.0/4"]
local6 = ["::1/128","fc00::/7","fe80::/10","ff02::/16"]
rules = []
for name in claude:
    rules += [f"AND,((DOMAIN-SUFFIX,{name}),(NETWORK,UDP)),REJECT", f"DOMAIN-SUFFIX,{name},海外出口"]
rules += [f"IP-CIDR,{leaf['server']}/32,跳板,no-resolve"]
rules += [f"IP-CIDR,{x},DIRECT,no-resolve" for x in local4]
rules += [f"IP-CIDR6,{x},DIRECT,no-resolve" for x in local6]
rules += ["DOMAIN-KEYWORD,mirrorakam,DIRECT"]
rules += [f"DOMAIN-SUFFIX,{x},DIRECT" for x in domestic]
rules += [
    "GEOSITE,geolocation-!cn,海外出口",
    "AND,((GEOSITE,geolocation-!cn),(NETWORK,UDP)),REJECT",
    "RULE-SET,guard-cn-direct,DIRECT",
    "RULE-SET,guard-cn-cidr,DIRECT,no-resolve",
    "NETWORK,UDP,REJECT",
    "MATCH,海外出口",
]
sources = {
    "guard-cn-direct": ("direct", "domain"),
    "guard-cn-cidr": ("cncidr", "ipcidr"),
}
providers = {}
for key, (suffix, behavior) in sources.items():
    providers[key] = {
        "type":"http","behavior":behavior,"format":"yaml",
        "interval":86400,"proxy":"海外出口",
        "path":f"./guard-rules/{suffix}.yaml",
        "url":f"https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/{suffix}.txt"
    }

def fetch(item):
    key,data=item
    result=subprocess.run(["/usr/bin/curl","-q","--noproxy","*","-fsS","--connect-timeout","4","--max-time","35",data["url"]],capture_output=True,check=True)
    payload=yaml.safe_load(result.stdout)["payload"]
    assert len(payload)>100
    path=stage / "runtime" / data["path"]
    path.parent.mkdir(mode=0o700,parents=True,exist_ok=True)
    path.write_bytes(result.stdout)
    return key,len(payload)

dns_policy={"+."+n:[cf] for n in claude}
dns_policy.update({"+."+n:domestic_dns for n in domestic})
dns_policy.update({"geosite:geolocation-!cn":[cf],"rule-set:guard-cn-direct":domestic_dns})
dns = {
    "enable": True, "ipv6": False, "enhanced-mode":"fake-ip",
    "default-nameserver":domestic_dns, "nameserver":[cf],
    "proxy-server-nameserver":domestic_dns, "nameserver-policy":dns_policy,
    "direct-nameserver":domestic_dns, "direct-nameserver-follow-policy":True,
}
overlay = {
    "geodata-mode": True,
    "ipv6":False,
    "profile":{"store-selected":True},
    "dns":dns,"proxy-groups":[
        {"name":"海外出口","type":"select","proxies":[leaf["name"]]},
        {"name":"跳板","type":"select","proxies":jump_nodes},
    ],
    "rule-providers":providers,
    "rules":rules,
}
base_config=load(base/"config.yaml")
base_config["ipv6"]=False
base_config["mode"]="rule"
base_config["tun"]["dns-hijack"]=["any:53", "tcp://any:53"]
verge=load(base/"verge.yaml")
verge["enable_tun_mode"]=True
verge["enable_auto_launch"]=True
verge["enable_dns_settings"]=False
per_profile=verge.get("profile_dns_settings")
if isinstance(per_profile,dict) and active["uid"] in per_profile:
    value=per_profile[active["uid"]]
    if isinstance(value,bool): per_profile[active["uid"]]=False
    elif isinstance(value,dict) and "enabled" in value: value["enabled"]=False
    else: assert value is None, "Profile DNS override schema requires inspection"
dump(stage/merge_path,overlay)
dump(stage/rules_path,{"prepend":[],"append":[],"delete":[]})
dump(stage/proxies_path,proxies)
dump(stage/"config.yaml",base_config)
dump(stage/"verge.yaml",verge)
with ThreadPoolExecutor() as executor:
    for name,count in executor.map(fetch,providers.items()):
        print(name, count)

candidate = copy.deepcopy(run)
candidate.update({k:v for k,v in overlay.items() if k not in ("dns","profile")})
candidate["dns"].update(dns)
candidate["profile"].update(overlay["profile"])
candidate["tun"]["dns-hijack"]=base_config["tun"]["dns-hijack"]
candidate["proxies"]=[leaf if n["name"]==leaf["name"] else n for n in candidate["proxies"]]
dump(stage/"runtime"/"trial.yaml",candidate)
for name in ("geosite.dat","geoip.dat","Country.mmdb","ASN.mmdb"):
    if (base/name).is_file() and not (stage/"runtime"/name).exists():
        os.link(base/name,stage/"runtime"/name)
runtime_test=subprocess.run([
    "/Applications/Clash Verge.app/Contents/MacOS/verge-mihomo","-t","-d",str(stage/"runtime"),"-f",str(stage/"runtime"/"trial.yaml")
],capture_output=True,text=True,timeout=45)
(stage/"syntax.log").write_text(runtime_test.stdout+runtime_test.stderr)
if runtime_test.returncode:
    for line in (runtime_test.stdout+runtime_test.stderr).splitlines():
        if re.search(r'configuration|invalid|parse|error|fatal|unsupported',line,re.I):
            print(re.sub(r'\b(?:\d{1,3}\.){3}\d{1,3}\b','[ip]',line))
    raise SystemExit(runtime_test.returncode)
digest=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
targets=[merge_path,rules_path,proxies_path,Path("config.yaml"),Path("verge.yaml")]
with (stage/"files.tsv").open("w") as f:
    for t in targets:
        print(digest(base/t),digest(stage/t),str(t),sep="\t",file=f)
(stage/"subscription.tsv").write_text(digest(subscription)+"\tprofiles/"+subscription.name+"\n")
print("syntax passed; selected entry and old subscription checked; jump options",len(jump_nodes),"rules",len(rules))
