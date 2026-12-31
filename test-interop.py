"""Exercise the installer's actual config generators with throwaway credentials."""
import contextlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
from urllib.parse import parse_qs, urlsplit

script = Path("us-proxy.sh").read_text()


def block(label):
    start = f"<<'{label}'\n"
    return script.split(start, 1)[1].split(f"\n{label}\n", 1)[0] + "\n"


def start(stack, *command):
    process = subprocess.Popen(command, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    stack.callback(process.wait)
    stack.callback(process.terminate)
    time.sleep(0.8)
    assert process.poll() is None, command


def test():
    assert block("CLASH_RULES") == Path("clash/config-template.yaml").read_text()
    core = os.environ["SING_BOX"]
    mihomo = os.environ["MIHOMO"]
    with tempfile.TemporaryDirectory() as tmp, contextlib.ExitStack() as stack:
        stack.callback(os.chdir, os.getcwd())
        os.chdir(tmp)
        keys = subprocess.check_output([core, "generate", "reality-keypair"])
        Path(".keys").write_bytes(keys)
        env = {}
        exec(block("CREATE"), env)
        subprocess.run([core, "check", "-c", "config.json"], check=True)
        stack.callback(setattr, sys, "argv", sys.argv)
        sys.argv = ["deploy", "127.0.0.1"]
        exec(block("EXPORT"), env)
        cfg = Path("us-unified.yaml").read_text()
        link = Path("node.txt").read_text()
        assert env["private"] not in cfg + link
        uri = urlsplit(link)
        query = parse_qs(uri.query)
        port = env["port"]
        assert uri.scheme == "vless" and uri.port == port and uri.username == env["uid"]
        for field, value in {"sid": env["sid"], "pbk": env["public"], "sni": env["host"],
                             "flow": env["flow"], "security": "reality"}.items():
            assert query[field] == [value] and value in cfg
        Path("full.yaml").write_text(cfg + block("CLASH_RULES"))
        subprocess.run([mihomo, "-t", "-d", tmp, "-f", "full.yaml"], check=True)

        # Isolate both listeners and force the request through the node.
        server = env["config"]
        server["inbounds"][0].update(listen="127.0.0.1", listen_port=28489)
        Path("local.json").write_text(json.dumps(server))
        local = cfg.replace("7897\n", "28797\n").replace(f"port: {port}", "port: 28489")
        Path("test.yaml").write_text(local + "rules:\n  - MATCH,US-VPS\n")
        start(stack, core, "run", "-c", "local.json")
        start(stack, mihomo, "-d", tmp, "-f", "test.yaml")
        result = subprocess.check_output([
            "curl", "-q", "-fsS", "--max-time", "20", "--noproxy", "",
            "-x", "socks5h://127.0.0.1:28797", "https://www.python.org/",
        ])
        assert b"Python.org" in result
        print(f"PASS REALITY + Vision HTTPS (export port {port})")


if __name__ == "__main__":
    test()
