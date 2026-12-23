"""A stand-in for Serena: serves small made-up X3D files, and logs each path asked for."""
import http.server

ADDRESS = 'https://webapps.cspace.berkeley.edu/pahma/imageserver/blobs/%s/content'
# the address is split between the first and the second megabyte the script reads
SPLIT = 'x' * ((1 << 20) - 80) + ADDRESS % 'tex-split'
FILES = {
    'model-one': '<X3D><ImageTexture url="%s"/></X3D>' % (ADDRESS % 'tex-one'),
    'model-two': '<X3D><ImageTexture url="%s"/><ImageTexture url="%s"/><ImageTexture url="%s"/></X3D>'
                 % (ADDRESS % 'tex-a', ADDRESS % 'tex-b', ADDRESS % 'tex-a'),
    'model-split': SPLIT,
    'model-none': '<X3D><ImageTexture url="local-file.jpg"/></X3D>',
    'model-cut': '<X3D><ImageTexture url="%s"/>' % (ADDRESS % 'tex-cut'),
}


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        with open('requests.log', 'a') as f:
            f.write('%s %s\n' % (self.path, 'User-Agent' if self.headers.get('User-Agent') else 'no User-Agent'))
        blob = self.path.split('/')[4]
        if blob == 'model-error':
            self.send_error(502)
            return
        body = FILES.get(blob, '<svg/>').encode()
        self.send_response(200)
        self.send_header('Content-Type', 'model/x3d+xml' if blob in FILES else 'image/svg+xml')
        self.send_header('Content-Length', str(len(body) + (1000 if blob == 'model-cut' else 0)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
with open('port.txt', 'w') as f:
    f.write(str(server.server_address[1]))
server.serve_forever()
