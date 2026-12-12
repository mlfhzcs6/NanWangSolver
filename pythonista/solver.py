# 南妄解卡工具 · Pythonista / a-Shell 版
# 手机直接跑，不用编译不用签名
import requests, hashlib, json, base64, time, threading, ui
from Crypto.Cipher import AES  # Pythonista 自带

UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_3_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3.1 Mobile/15E148 Safari/604.1"
API_BASES = ["https://api.platoboost.net", "https://api.platorelay.com"]
INVALID_MARKERS = ["invalid ticket","does not exist","invalid payload","expired","not found","invalid session"]
FALLBACK_SERVICES = [3,6,8,7,5,2,1]
HEADERS = {"User-Agent":UA,"Content-Type":"application/json","Accept":"application/json, text/plain, */*",
           "x-client-name":"platoboost webclient","x-client-version":"9.0.0"}

def identifier_for(s): return hashlib.sha256(s.strip().lower().encode()).hexdigest()
def identifier_nw(): return identifier_for("guest-network-%d" % (int(time.time()*1000)))

def aes_ctr_hex(plain, key, iv):
    c = AES.new(key[:16].encode(), AES.MODE_CTR, nonce=b"", initial_value=iv[:16].encode())
    return c.encrypt(plain.encode()).hex()

def meta_plain():
    return json.dumps({"browserInfo":[{"screen":"390x844","ua":UA,"time":int(time.time()*1000)}]})

def stream_plain():
    return json.dumps({"events":[{"event":0,"data":{"time":int(time.time()*1000)}}]})

def http_raw(method, url, body=None):
    return requests.request(method, url, data=body, headers=HEADERS, timeout=15).text

def b64url_decode(s):
    s = s.replace('-','+').replace('_','/')
    s += '=' * ((4 - len(s)%4)%4)
    return base64.b64decode(s).decode('utf-8', 'ignore')

def extract_ticket(s):
    if not s or 'd=' not in s: return None
    t = s[s.index('d=')+2:]
    for c in ['&#','&','#',' ']:
        if c in t: t = t[:t.index(c)]
    return t or None

def query_param(url, name):
    if '?' not in url: return None
    for kv in url[url.index('?')+1:].split('&'):
        if '=' in kv and kv.split('=',1)[0]==name: return kv.split('=',1)[1]
    return None

def decode_callback_url(url):
    r = query_param(url,'r')
    if not r: return None
    dec = b64url_decode(r)
    return dec if dec.startswith('http') else None

def step_http(ticket, service):
    i1,i2 = ticket[:16], ticket[16:32]
    s1,s2 = ticket[1:17], ticket[17:33]
    payload = json.dumps({"captcha":None,"meta":aes_ctr_hex(meta_plain(),i1,i2),
                          "stream":aes_ctr_hex(stream_plain(),s1,s2),"resolved":True})
    body = http_raw("PUT", f"https://auth.platorelay.com/api/session/step?ticket={ticket}&service={service}", payload)
    try: j = json.loads(body)
    except: return {"ok":False,"key":"","url":"","error":"non-json"}
    d = j.get("data") or {}
    key, url = d.get("key",""), d.get("url","")
    if j.get("success") is True or key:
        return {"ok":True,"key":key,"url":url,"error":""}
    return {"ok":False,"key":key,"url":url,"error":j.get("message") or j.get("error") or "step-failed"}

def do_step_with_retry(ticket, service, log):
    for attempt in range(3):
        r = step_http(ticket, service)
        if r["ok"]: return r
        for s in FALLBACK_SERVICES:
            if s != service:
                r2 = step_http(ticket, s)
                if r2["ok"]: return r2
        log(f"[{attempt}] step 失败，600ms 后重试…")
        time.sleep(0.6)
    return {"ok":False,"key":"","url":"","error":"step-failed"}

def check_key(ticket):
    body = http_raw("GET", f"https://auth.platorelay.com/api/session/status?ticket={ticket}")
    try: j = json.loads(body)
    except: return None
    d = j.get("data") or {}
    k = d.get("key","")
    return k if k and k != "KEY_NOT_FOUND" else None

def whitelist_valid(identifier, key):
    body = http_raw("GET", f"{API_BASES[0]}/public/whitelist/6?identifier={identifier}&key={key}")
    try: j = json.loads(body)
    except: return False
    if "valid" in j: return bool(j["valid"])
    return "data" in j and j["data"] is not None

def poll_for_key(ticket, log):
    for _ in range(20):
        k = check_key(ticket)
        if k: log("    [+] 轮询到卡密"); return k
        time.sleep(0.4)
    log("轮询超时")
    return None

def solve_chain(ticket, log):
    for round_ in range(3):
        k = check_key(ticket)
        if k: log("[+] 直接命中卡密"); return k
        log(f"[{round_}] 查询元数据...")
        body = http_raw("GET", f"https://auth.platorelay.com/api/session/metadata?ticket={ticket}")
        try: j = json.loads(body)
        except: log("metadata 非 JSON"); continue
        err = (j.get("error") or "") + " " + (j.get("message") or "")
        if any(m in err.lower() for m in INVALID_MARKERS):
            log("链接无效或已过期"); return None
        service = 3
        d = j.get("data") or {}
        if d.get("activeRevenueProfile"): service = d["activeRevenueProfile"].get("service",3)
        else: service = d.get("service",3)
        log(f"[{round_}] 执行 step (service={service})...")
        r = do_step_with_retry(ticket, service, log)
        if r["ok"] and r["key"]:
            log("[+] 通过 step 获取卡密"); return r["key"]
        k = poll_for_key(ticket, log)
        if k: return k
        d2 = (j.get("data") or {})
        url = d2.get("url","")
        if url and url != "about:blank":
            cb = decode_callback_url(url)
            if cb:
                next_ = extract_ticket(cb)
                if next_ and len(next_)>=0x21 and next_ != ticket:
                    log("    → 跟随回调链接继续...")
                    return solve_chain(next_, log)
    log("求解失败（多轮未生成卡密）")
    return None

def solve_for_hwid(hwid, log):
    identifier = identifier_for(hwid)
    log(f"HWID → {identifier[:16]}...")
    log("[1/3] 发起授权请求 (/public/start)")
    body = http_raw("POST", f"{API_BASES[0]}/public/start", json.dumps({"service":6,"identifier":identifier}))
    try: j = json.loads(body)
    except: log("start 响应非 JSON"); return None
    if j.get("success") is False: log("start 返回 success=false"); return None
    d = j.get("data") or {}
    ticket = d.get("url","") or d.get("d","")
    if ticket and 'd=' in ticket: ticket = extract_ticket(ticket) or ""
    if len(ticket or "") < 0x21: log("start 响应无有效 d 参数"); return None
    log(f"[2/3] 解链 {ticket[:24]}...")
    key = solve_chain(ticket, log)
    if not key: log("求解链路未生成卡密"); return None
    log("[3/3] 白名单校验")
    if not whitelist_valid(identifier, key): log("白名单校验失败"); return None
    log("[+] 卡密有效")
    return key

def solve_no_hwid(link, log):
    t0 = extract_ticket(link.strip())
    if t0:
        k = check_key(t0)
        if k: log("[+] 节点已发卡"); return k
    log("[1/3] 发起授权请求（免 HWID）")
    body = http_raw("POST", f"{API_BASES[0]}/public/start", json.dumps({"service":6,"identifier":identifier_nw()}))
    try: j = json.loads(body)
    except: log("start 响应非 JSON"); return None
    d = j.get("data") or {}
    ticket = d.get("url","")
    if ticket: ticket = extract_ticket(ticket) or ""
    if len(ticket or "") < 0x21: log("start 响应无有效 d 参数"); return None
    log("[2/3] 解链（不抢着退出）")
    key = solve_chain(ticket, log)
    if not key: log("解链未生成卡密"); return None
    log("[3/3] 无需 HWID，无需白名单校验")
    log("[+] 卡密已就绪")
    return key

# ---- UI ----
logs = []
def log(s):
    logs.append(s)
    tv.text = "\n".join(logs[-200:])
    tv.content_size  # scroll

v = ui.View(background_color='#1b1b22')
v.name = '南妄解卡工具'
hwid_f = ui.TextField(placeholder='64 位 HWID', frame=(20,80,280,36), flex='W')
link_f = ui.TextField(placeholder='auth.platorelay.com/a?d=…', frame=(20,126,280,36), flex='W')
tv = ui.TextView(frame=(20,180,280,320), flex='WH', background_color='#24242e', text_color='#dcdcdc', font=('Menlo',11), editable=False)
def solve(sender):
    log("=== 开始解密 ===")
    def work():
        k = solve_for_hwid(hwid_f.text, log)
        if k:
            log("[+] " + k)
            import clipboard; clipboard.set(k)
    threading.Thread(target=work).start()
def solve_nw(sender):
    log("=== 开始免HWID 解密 ===")
    def work():
        k = solve_no_hwid(link_f.text, log)
        if k:
            log("[+] " + k)
            import clipboard; clipboard.set(k)
    threading.Thread(target=work).start()
b1 = ui.Button(title='开始解密', frame=(20,510,135,40), flex='W', background_color='#E0A760', action=solve)
b2 = ui.Button(title='免HWID 解卡', frame=(165,510,135,40), flex='W', background_color='#3a3a46', action=solve_nw)
v.add_subview(hwid_f); v.add_subview(link_f); v.add_subview(tv); v.add_subview(b1); v.add_subview(b2)
v.present('sheet')
