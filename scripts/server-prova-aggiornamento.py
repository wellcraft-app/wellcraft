#!/usr/bin/env python3
"""Server finto per scripts/prova-aggiornamento-desk.sh: solo 127.0.0.1, scrive ogni richiesta con tutte le intestazioni.
Uso: server-prova-aggiornamento.py <porta> <cartella> <registro>. Se nella cartella c'è il file `interrompi`, le immagini si fermano a metà."""
import http.server, os, sys

port, root, log = int(sys.argv[1]), sys.argv[2], sys.argv[3]


class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        with open(log, "a") as f:
            f.write(f"{self.command} {self.path}\n" + "".join(f"    {k}: {v}\n" for k, v in self.headers.items()))
        path = os.path.join(root, os.path.basename(self.path.split("?")[0]))
        if not os.path.isfile(path):
            return self.send_error(404)
        data = open(path, "rb").read()
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        if path.endswith(".dmg") and os.path.exists(os.path.join(root, "interrompi")):
            self.wfile.write(data[: len(data) // 2])
            self.wfile.flush()
            self.connection.close()
            return
        self.wfile.write(data)

    def log_message(self, *a):
        pass


http.server.ThreadingHTTPServer(("127.0.0.1", port), H).serve_forever()
