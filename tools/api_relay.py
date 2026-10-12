"""HTTPS relay to the HN APIs, for running the plugin inside a desktop KOReader on a machine
whose only way out is an HTTP proxy, which LuaSocket can't use (see docs/testing.md).

Serves https://127.0.0.1:8765/firebase/... and /algolia/... from the real APIs, with a
self-signed certificate (LuaSec doesn't verify certificates by default). Logs each request.

Usage (Python 3 standard library only):
    python3 tools/api_relay.py CERT KEY [--cafile CA] [--delay SECONDS]
"""
import argparse
import http.server
import ssl
import time
import urllib.error
import urllib.request

ROUTES = {"/firebase/": "https://hacker-news.firebaseio.com/", "/algolia/": "https://hn.algolia.com/"}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("cert")
    parser.add_argument("key")
    parser.add_argument("--cafile", default=None, help="CA bundle, if HTTPS goes through a custom proxy")
    parser.add_argument("--delay", type=float, default=0, help="seconds to hold each response, e.g. to test cancelling")
    args = parser.parse_args()
    upstream = ssl.create_default_context(cafile=args.cafile)

    class Relay(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            for prefix, base in ROUTES.items():
                if self.path.startswith(prefix):
                    try:
                        with urllib.request.urlopen(base + self.path[len(prefix):], timeout=60,
                                                    context=upstream) as response:
                            code, body = response.status, response.read()
                    except urllib.error.HTTPError as error:
                        code, body = error.code, error.read()
                    time.sleep(args.delay)
                    self.send_response(code)
                    self.send_header("Content-Type", "application/json")
                    self.send_header("Content-Length", str(len(body)))
                    self.end_headers()
                    self.wfile.write(body)
                    return
            self.send_error(404)

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 8765), Relay)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(args.cert, args.key)
    server.socket = context.wrap_socket(server.socket, server_side=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
