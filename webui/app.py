"""Single-process, loopback-only optional dashboard."""
from contextlib import asynccontextmanager
from pathlib import Path
import os
from typing import Annotated

from fastapi import FastAPI, HTTPException, Request, Query
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles

from webui.core import Runner, status, valid_request

runner = Runner()
STATIC = Path(__file__).parent / 'static'


@asynccontextmanager
async def lifespan(app):
    if os.geteuid() == 0:
        raise RuntimeError('The dashboard must run as a normal user')
    yield


app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None, lifespan=lifespan)


@app.middleware('http')
async def local_only(request: Request, call_next):
    if not valid_request(request.headers.get('host'), request.headers.get('origin'),
                         request.client.host if request.client else None,
                         request.method, request.headers.get('x-pi-maintenance')):
        return JSONResponse({'detail': 'Local same-origin access required'}, status_code=403)
    response = await call_next(request)
    response.headers['Content-Security-Policy'] = "default-src 'self'; frame-ancestors 'none'; object-src 'none'; base-uri 'none'"
    response.headers['X-Content-Type-Options'] = 'nosniff'
    response.headers['Cache-Control'] = 'no-store'
    return response


@app.get('/')
def index():
    return FileResponse(STATIC / 'index.html')


@app.get('/api/status')
def get_status():
    return {**status(), **runner.snapshot()}


@app.get('/api/logs/{script_name}', responses={404: {'description': 'Unknown task'}})
def logs(script_name: str, lines: Annotated[int, Query(ge=1, le=1000)] = 100, errors_only: bool = False):
    try:
        return runner.snapshot(errors_only, script_name, lines)
    except ValueError as error:
        raise HTTPException(404, str(error)) from error


@app.post('/api/run/{task}', status_code=202, responses={
    403: {'description': 'Task unavailable or insufficient permissions'},
    404: {'description': 'Unknown task'}, 409: {'description': 'Task already running'}})
def run(task: str):
    try:
        runner.start(task)
    except ValueError as error:
        raise HTTPException(404, str(error)) from error
    except (PermissionError, FileNotFoundError) as error:
        raise HTTPException(403, str(error)) from error
    except RuntimeError as error:
        raise HTTPException(409, str(error)) from error
    return {'accepted': task}


app.mount('/static', StaticFiles(directory=STATIC), name='static')

if __name__ == '__main__':
    import uvicorn
    uvicorn.run(app, host='127.0.0.1', port=8765, proxy_headers=False, workers=1)
