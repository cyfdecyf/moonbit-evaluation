from aiohttp import web
import json
def fib(n):
    a, b = 0, 1
    for _ in range(n):
        a, b = b, a + b
    return a
async def root(req): return web.Response(text='Hello, World!', content_type='text/plain')
async def js(req): return web.json_response({'message': 'Hello, World!', 'ok': True})
async def fib_h(req):
    try:
        n = int(req.match_info['n'])
        if n < 0 or n > 90: raise ValueError
    except ValueError:
        return web.Response(status=400, text='Bad Request')
    return web.Response(text=str(fib(n)), content_type='text/plain')
app = web.Application()
app.router.add_get('/', root); app.router.add_get('/json', js); app.router.add_get('/fib/{n}', fib_h)
web.run_app(app, host='127.0.0.1', port=8082, print=lambda *_: print('python listening on 8082'))
