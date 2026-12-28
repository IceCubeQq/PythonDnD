import os
import json
import random
from http.server import BaseHTTPRequestHandler, HTTPServer

with open('monsters.json', 'r', encoding='utf-8') as f:
    MONSTERS = json.load(f)

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header('Content-type', 'application/json')
        self.end_headers()
        response = {
            "service": "dnd-serverless",
            "status": "ok",
            "monster": random.choice(MONSTERS)
        }
        self.wfile.write(json.dumps(response).encode())

    def log_message(self, format, *args):
        pass

if __name__ == '__main__':
    port = int(os.environ.get('PORT', 8080))
    HTTPServer(('0.0.0.0', port), Handler).serve_forever()