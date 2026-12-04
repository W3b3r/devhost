#!/usr/bin/env python3
"""devhost MCP server: lets AI assistants (Claude, Cursor, …) manage the local devhost environment.

Transport: JSON-RPC 2.0 over stdio, one message per line (MCP stdio transport).
Only the Python standard library is used (Python 3.9 or later).

Every tool runs the devhost command line, so the rules of devhost stay in one place.
The devhost script is found in this order:
  1. the DEVHOST_BIN environment variable (set by `devhost mcp`);
  2. ../macos/devhost (macOS) or ../windows/devhost.ps1 (Windows), next to this file;
  3. `devhost` in the PATH.

Out of scope on purpose: share (public ngrok tunnels), autostart, db shell/login, edit.
"""
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request

SERVER_VERSION = "0.3.5"
PROTOCOLS = ["2025-06-18", "2025-03-26", "2024-11-05"]
HERE = os.path.dirname(os.path.abspath(__file__))
IS_WINDOWS = os.name == "nt"

INSTRUCTIONS = (
    "devhost is a local PHP development environment: Apache virtual hosts with HTTPS (mkcert), "
    "one PHP version per site, MySQL, and Mailpit, which catches every email sent by PHP. "
    "Use list_sites and site_info before changing a site. Site domains usually end in .local. "
    "Destructive tools (remove_site, db_drop, mail_clear) need confirm=true: ask the user first. "
    "File paths must be absolute. Starting services may show an administrator password dialog on macOS."
)

ANSI = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")
DOMAIN = r"^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$"
PHP_VER = r"^\d\.\d$"
NAME = r"^[A-Za-z0-9_][A-Za-z0-9_$-]*$"


class ToolError(Exception):
    pass


# ---------------------------------------------------------------- devhost command
def devhost_cmd():
    b = os.environ.get("DEVHOST_BIN", "")
    if not b:
        cand = os.path.join(HERE, "..", "windows", "devhost.ps1") if IS_WINDOWS else os.path.join(HERE, "..", "macos", "devhost")
        b = os.path.normpath(cand) if os.path.exists(cand) else "devhost"
    if b.lower().endswith(".ps1"):
        return ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", b]
    return [b]


def run(args, timeout=180):
    env = dict(os.environ)
    env["DEVHOST_LANG"] = "en"
    env["NO_COLOR"] = "1"
    try:
        p = subprocess.run(devhost_cmd() + [str(a) for a in args], stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env, timeout=timeout)
    except FileNotFoundError:
        raise ToolError("devhost not found: set DEVHOST_BIN to the devhost script")
    except subprocess.TimeoutExpired:
        raise ToolError("devhost %s did not finish within %d seconds" % (" ".join(map(str, args)), timeout))
    out = ANSI.sub("", p.stdout.decode("utf-8", "replace")).strip()
    return out or "(no output)", p.returncode != 0


# ---------------------------------------------------------------- argument checks
def arg(a, key, pattern=None, required=True, default=None):
    v = a.get(key, default)
    if v is None or v == "":
        if required:
            raise ToolError("missing argument: %s" % key)
        return default
    v = str(v)
    if pattern and not re.match(pattern, v):
        raise ToolError("invalid %s: %s" % (key, v))
    return v


def abs_path(a, key, required=True):
    v = arg(a, key, required=required)
    if v is None:
        return None
    v = os.path.expanduser(v)
    if not os.path.isabs(v):
        raise ToolError("%s must be an absolute path: %s" % (key, v))
    return v


def confirmed(a, what):
    if a.get("confirm") is not True:
        raise ToolError("%s is destructive: ask the user, then call again with confirm=true" % what)


def on_args(a):
    inst = arg(a, "instance", NAME, required=False)
    return ["--on", inst] if inst else []


# ---------------------------------------------------------------- Mailpit
def mail_base():
    out, failed = run(["mail", "--url"], timeout=30)
    url = out.strip().splitlines()[-1] if out else ""
    if failed or not url.startswith("http"):
        raise ToolError("cannot find the Mailpit address: %s" % out)
    return url.rstrip("/")


def mail_api(method, path, query=None):
    url = mail_base() + "/api/v1/" + path
    if query:
        url += "?" + urllib.parse.urlencode(query)
    req = urllib.request.Request(url, method=method, headers={"Accept": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            body = r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        if e.code == 404:
            raise ToolError("email not found (Mailpit answered 404)")
        raise ToolError("Mailpit error %s: %s" % (e.code, e.reason))
    except urllib.error.URLError as e:
        raise ToolError("Mailpit is not answering (%s): start it with the service tool (service=mail)" % e)
    return json.loads(body) if body.strip() else {}


def addr(x):
    if not x:
        return ""
    if isinstance(x, list):
        return ", ".join(addr(i) for i in x)
    name, mail = x.get("Name", ""), x.get("Address", "")
    return "%s <%s>" % (name, mail) if name else mail


def mail_list(a):
    limit = max(1, min(int(a.get("limit", 20) or 20), 200))
    q = a.get("query")
    data = mail_api("GET", "search", {"query": q, "limit": limit}) if q else mail_api("GET", "messages", {"limit": limit})
    msgs = data.get("messages") or data.get("Messages") or []
    if not msgs:
        return "No emails" + (" for: %s" % q if q else "")
    lines = ["%d of %s emails" % (len(msgs), data.get("messages_count", data.get("total", "?")))]
    for m in msgs:
        lines.append("- id %s | %s | from %s | to %s | %s" % (
            m.get("ID"), m.get("Created", "")[:19].replace("T", " "), addr(m.get("From")), addr(m.get("To")), m.get("Subject", "")))
    return "\n".join(lines)


LINK = re.compile(r"""https?://[^\s"'<>)\]]+""")


def mail_read(a):
    mid = arg(a, "id", r"^[A-Za-z0-9_-]+$")
    m = mail_api("GET", "message/" + mid)
    text = m.get("Text") or ""
    if not text and m.get("HTML"):
        text = re.sub(r"<[^>]+>", " ", m["HTML"])
        text = re.sub(r"[ \t]+", " ", text)
    links = []
    for u in LINK.findall((m.get("HTML") or "") + "\n" + (m.get("Text") or "")):
        u = u.replace("&amp;", "&")
        if u not in links:
            links.append(u)
    out = ["Subject: %s" % m.get("Subject", ""), "From: %s" % addr(m.get("From")), "To: %s" % addr(m.get("To")),
           "Date: %s" % m.get("Date", ""), "", text.strip()[:20000]]
    if links:
        out += ["", "Links:"] + ["- " + u for u in links[:50]]
    return "\n".join(out)


def mail_clear(a):
    confirmed(a, "Deleting every email in Mailpit")
    mail_api("DELETE", "messages")
    return "All emails deleted from Mailpit"


# ---------------------------------------------------------------- tools
def S(props=None, required=None):
    return {"type": "object", "properties": props or {}, "required": required or [], "additionalProperties": False}


P_DOMAIN = {"type": "string", "description": "Site domain, e.g. shop.local"}
P_VERSION = {"type": "string", "description": "PHP version X.Y, e.g. 8.3"}
P_INST = {"type": "string", "description": "MySQL instance name from the devhost configuration (default instance if omitted)"}
P_CONFIRM = {"type": "boolean", "description": "Must be true: confirms the user agreed to this destructive action"}
P_TARGET = {"type": "string", "description": "apache, php@X.Y or a site domain (default apache)"}
P_SERVICE = {"type": "string", "description": "all (default), apache, php, php@X.Y, mail, db or a MySQL instance name"}
LEVELS = ["all", "dev", "warn", "error", "none", "default"]

RO = {"readOnlyHint": True, "destructiveHint": False, "openWorldHint": False}
RW = {"readOnlyHint": False, "destructiveHint": False, "openWorldHint": False}
DEL = {"readOnlyHint": False, "destructiveHint": True, "openWorldHint": False}


def t_add_site(a):
    args = ["add", arg(a, "domain", DOMAIN), "--root", abs_path(a, "root")]
    if a.get("php"):
        args += ["--php", arg(a, "php", PHP_VER)]
    if a.get("db"):
        args += ["--db", arg(a, "db", NAME)]
    if a.get("aliases"):
        al = [str(x) for x in a["aliases"]] if isinstance(a["aliases"], list) else str(a["aliases"]).split(",")
        for x in al:
            if not re.match(DOMAIN, x.strip()):
                raise ToolError("invalid alias: %s" % x)
        args += ["--alias", ",".join(x.strip() for x in al)]
    if a.get("project"):
        args += ["--project", abs_path(a, "project")]
    if a.get("ssl") is False:
        args.append("--no-ssl")
    return run(args, timeout=300)


def t_remove_site(a):
    d = arg(a, "domain", DOMAIN)
    confirmed(a, "Removing the site %s" % d)
    return run(["remove", d] + (["--keep-cert"] if a.get("keep_cert") else []), timeout=300)


def t_db_drop(a):
    n = arg(a, "name", NAME)
    confirmed(a, "Dropping the database %s" % n)
    return run(["db", "drop", n, "--yes"] + on_args(a))


def t_set_site_db(a):
    ds = a.get("domains")
    if isinstance(ds, str):
        ds = ds.split(",")
    if not isinstance(ds, list) or not ds or len(ds) > 100:
        raise ToolError("domains: a list of 1-100 site domains is required")
    ds = [str(d).strip() for d in ds]
    for d in ds:
        if not re.match(DOMAIN, d):
            raise ToolError("invalid domain: %s" % d)
    return run(["db", "use"] + ds + ["--on", arg(a, "instance", NAME)])


def t_db_export(a):
    n = arg(a, "name", NAME)
    f = abs_path(a, "file", required=False)
    if not f:
        import time
        f = os.path.join(os.path.expanduser("~"), "%s-%s.sql.gz" % (n, time.strftime("%Y%m%d-%H%M")))
    return run(["db", "export", n, f] + on_args(a), timeout=1800)


def t_service(a):
    act = arg(a, "action", r"^(start|stop|restart)$")
    svc = arg(a, "service", r"^(all|apache|php|php@\d\.\d|mail|db|[A-Za-z0-9_-]+)$", required=False, default="all")
    return run([act] if svc == "all" else [act, svc], timeout=300)


def t_logs(a):
    t = arg(a, "target", r"^(apache|php@\d\.\d|[a-z0-9]([a-z0-9.-]*[a-z0-9])?)$", required=False, default="apache")
    n = max(1, min(int(a.get("lines", 100) or 100), 2000))
    return run(["logs", t, "-n", n])


TOOLS = [
    # read-only
    ("status", "Status of the devhost services: Apache, PHP versions, MySQL instances, Mailpit.", S(), RO,
     lambda a: run(["status"])),
    ("list_sites", "List the sites with their PHP version, database instance, SSL, state and document root. "
     "Optional text: only the sites whose domain, aliases, PHP version, database or root contain it (case-insensitive).",
     S({"text": {"type": "string", "description": "Filter text, e.g. shop or 7.4"}}), RO,
     lambda a: run(["list"] + ([arg(a, "text", r"^[^\x00-\x1f]{1,100}$")] if a.get("text") else []))),
    ("site_info", "Details of one site: aliases, root, project folder, PHP version and ports, error level, database, certificate, log path.",
     S({"domain": P_DOMAIN}, ["domain"]), RO, lambda a: run(["info", arg(a, "domain", DOMAIN)])),
    ("php_versions", "Installed PHP versions with their ports, state and number of sites.", S(), RO,
     lambda a: run(["php", "list"])),
    ("php_levels", "Error reporting level of each PHP version and of the sites with a custom level.", S(), RO,
     lambda a: run(["php", "level"])),
    ("xdebug_status", "Whether Xdebug is on, off or not installed for each PHP version.", S(), RO,
     lambda a: run(["php", "xdebug"])),
    ("doctor", "Check the environment and report problems with suggested fixes.", S(), RO,
     lambda a: run(["doctor"], timeout=300)),
    ("logs", "Last lines of an error log: Apache, a PHP version (php@X.Y) or a site.",
     S({"target": P_TARGET, "lines": {"type": "integer", "description": "Number of lines (default 100, max 2000)"}}), RO, t_logs),
    ("db_list", "List the databases of a MySQL instance.", S({"instance": P_INST}), RO,
     lambda a: run(["db", "list"] + on_args(a))),
    ("mail_list", "List the emails caught by Mailpit (newest first). Optional Mailpit search query, e.g. to:user@example.com or subject:reset.",
     S({"limit": {"type": "integer", "description": "Max emails (default 20)"}, "query": {"type": "string", "description": "Mailpit search query"}}),
     RO, lambda a: (mail_list(a), False)),
    ("mail_read", "Read one email caught by Mailpit: headers, text and the links it contains (useful for confirmation or reset links). Use id=latest for the newest.",
     S({"id": {"type": "string", "description": "Email id from mail_list, or latest"}}, ["id"]), RO, lambda a: (mail_read(a), False)),
    # changes
    ("add_site", "Create a site: Apache virtual host, HTTPS certificate and hosts entry. The domain gets the default TLD if it has no dot.",
     S({"domain": P_DOMAIN, "root": {"type": "string", "description": "Absolute path of the public folder (document root)"},
        "php": P_VERSION, "db": P_INST,
        "aliases": {"type": "array", "items": {"type": "string"}, "description": "Extra domains for the same site"},
        "project": {"type": "string", "description": "Absolute path of the project folder, if different from the root's parent"},
        "ssl": {"type": "boolean", "description": "Create an HTTPS certificate (default true)"}}, ["domain", "root"]), RW, t_add_site),
    ("remove_site", "Remove a site from devhost. Project files and databases are never deleted.",
     S({"domain": P_DOMAIN, "keep_cert": {"type": "boolean"}, "confirm": P_CONFIRM}, ["domain", "confirm"]), DEL, t_remove_site),
    ("set_php", "Change the PHP version of a site.", S({"domain": P_DOMAIN, "version": P_VERSION}, ["domain", "version"]), RW,
     lambda a: run(["php", arg(a, "domain", DOMAIN), arg(a, "version", PHP_VER)], timeout=300)),
    ("set_php_level", "Set the error reporting level of a PHP version or of a single site. Levels: all, dev, warn, error, none; default resets it.",
     S({"target": {"type": "string", "description": "PHP version X.Y or site domain"}, "level": {"type": "string", "enum": LEVELS}}, ["target", "level"]),
     RW, lambda a: run(["php", "level", arg(a, "target", r"^(\d\.\d|[a-z0-9]([a-z0-9.-]*[a-z0-9])?)$"), arg(a, "level", "^(%s)$" % "|".join(LEVELS))])),
    ("xdebug", "Turn Xdebug on or off for a PHP version (port 9003, started by the trigger).",
     S({"version": P_VERSION, "state": {"type": "string", "enum": ["on", "off"]}}, ["version", "state"]), RW,
     lambda a: run(["php", "xdebug", arg(a, "version", PHP_VER), arg(a, "state", r"^(on|off)$")], timeout=600)),
    ("set_site_enabled", "Enable or disable a site.", S({"domain": P_DOMAIN, "enabled": {"type": "boolean"}}, ["domain", "enabled"]), RW,
     lambda a: run(["enable" if a.get("enabled") else "disable", arg(a, "domain", DOMAIN)], timeout=300)),
    ("service", "Start, stop or restart devhost services.",
     S({"action": {"type": "string", "enum": ["start", "stop", "restart"]}, "service": P_SERVICE}, ["action"]), RW, t_service),
    ("rebuild", "Regenerate the Apache and PHP configuration from the site files and reload Apache.", S(), RW,
     lambda a: run(["rebuild"], timeout=300)),
    ("ssl_renew", "Regenerate the HTTPS certificate of a site.", S({"domain": P_DOMAIN}, ["domain"]), RW,
     lambda a: run(["ssl", arg(a, "domain", DOMAIN)], timeout=300)),
    ("set_site_db", "Set the MySQL instance a site uses (shown by site_info, default for db tools). It does not change the "
     "application's own connection settings (.env, wp-config.php...): tell the user the instance port.",
     S({"domains": {"type": "array", "items": {"type": "string"}, "description": "Site domains"},
        "instance": {"type": "string", "description": "MySQL instance name from the devhost configuration"}}, ["domains", "instance"]),
     RW, t_set_site_db),
    ("db_create", "Create an empty utf8mb4 database.", S({"name": {"type": "string"}, "instance": P_INST}, ["name"]), RW,
     lambda a: run(["db", "create", arg(a, "name", NAME)] + on_args(a))),
    ("db_import", "Import a .sql or .sql.gz dump into a database (created if missing). The file path must be absolute.",
     S({"name": {"type": "string"}, "file": {"type": "string", "description": "Absolute path of the dump"}, "instance": P_INST}, ["name", "file"]),
     RW, lambda a: run(["db", "import", arg(a, "name", NAME), abs_path(a, "file")] + on_args(a), timeout=3600)),
    ("db_export", "Export a database to a .sql.gz file (default: home folder, name-date.sql.gz).",
     S({"name": {"type": "string"}, "file": {"type": "string", "description": "Absolute path of the output file"}, "instance": P_INST}, ["name"]),
     RW, t_db_export),
    ("db_drop", "Permanently delete a database.", S({"name": {"type": "string"}, "instance": P_INST, "confirm": P_CONFIRM}, ["name", "confirm"]),
     DEL, t_db_drop),
    ("logs_clear", "Empty log files: all, apache, php, php@X.Y or a site domain.",
     S({"target": {"type": "string", "description": "all (default), apache, php, php@X.Y or a site domain"}}), RW,
     lambda a: run(["logs", "clear", arg(a, "target", r"^(all|apache|php|php@\d\.\d|[a-z0-9]([a-z0-9.-]*[a-z0-9])?)$", required=False, default="all")])),
    ("mail_clear", "Delete every email caught by Mailpit.", S({"confirm": P_CONFIRM}, ["confirm"]), DEL, lambda a: (mail_clear(a), False)),
]
BY_NAME = {t[0]: t for t in TOOLS}


def tool_list():
    out = []
    for name, desc, schema, ann, _ in TOOLS:
        out.append({"name": name, "description": desc, "inputSchema": schema,
                    "annotations": dict(ann, title=name.replace("_", " "))})
    return out


def call_tool(name, a):
    t = BY_NAME.get(name)
    if not t:
        return None
    try:
        text, failed = t[4](a or {})
    except ToolError as e:
        text, failed = str(e), True
    except (ValueError, TypeError) as e:
        text, failed = "invalid arguments: %s" % e, True
    return {"content": [{"type": "text", "text": text}], "isError": bool(failed)}


# ---------------------------------------------------------------- JSON-RPC over stdio
def send(obj):
    sys.stdout.buffer.write(json.dumps(obj, ensure_ascii=False).encode("utf-8") + b"\n")
    sys.stdout.buffer.flush()


def handle(msg):
    mid = msg.get("id")
    method = msg.get("method", "")
    params = msg.get("params") or {}
    if mid is None:          # notification (notifications/initialized, cancelled, …): no answer
        return
    if method == "initialize":
        want = params.get("protocolVersion")
        result = {"protocolVersion": want if want in PROTOCOLS else PROTOCOLS[0],
                  "capabilities": {"tools": {"listChanged": False}},
                  "serverInfo": {"name": "devhost", "version": SERVER_VERSION},
                  "instructions": INSTRUCTIONS}
    elif method == "ping":
        result = {}
    elif method == "tools/list":
        result = {"tools": tool_list()}
    elif method == "tools/call":
        result = call_tool(params.get("name", ""), params.get("arguments") or {})
        if result is None:
            send({"jsonrpc": "2.0", "id": mid, "error": {"code": -32602, "message": "unknown tool: %s" % params.get("name")}})
            return
    else:
        send({"jsonrpc": "2.0", "id": mid, "error": {"code": -32601, "message": "method not found: %s" % method}})
        return
    send({"jsonrpc": "2.0", "id": mid, "result": result})


def main():
    for raw in sys.stdin.buffer:
        # strip a UTF-8 BOM: Windows PowerShell 5.1 adds one when it pipes text to a program
        line = raw.decode("utf-8", "replace").lstrip("﻿").strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except ValueError:
            send({"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "parse error"}})
            continue
        for m in (msg if isinstance(msg, list) else [msg]):
            try:
                handle(m)
            except Exception as e:  # keep the server alive whatever happens in one request
                if isinstance(m, dict) and m.get("id") is not None:
                    send({"jsonrpc": "2.0", "id": m["id"], "error": {"code": -32603, "message": str(e)}})


if __name__ == "__main__":
    main()
