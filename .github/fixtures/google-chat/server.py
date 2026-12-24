# A stand-in for Google Chat: saves the message it gets in the file named by the argument.
import http.server
import sys


class Chat(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        with open(sys.argv[1], "wb") as message:
            message.write(self.rfile.read(int(self.headers["Content-Length"])))
        self.send_response(200)
        self.end_headers()


http.server.HTTPServer(("127.0.0.1", 8099), Chat).serve_forever()
