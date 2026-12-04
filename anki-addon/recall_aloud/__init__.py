"""Recall Aloud: review your Anki cards out loud. Tools -> Recall Aloud opens a voice
review page in your browser that reads cards, grades spoken answers and saves real reviews."""
import os
import threading
import webbrowser

from aqt import mw
from aqt.qt import QAction
from aqt.utils import showWarning

from . import core
from .server import Server

_HERE = os.path.dirname(__file__)
_server = None


def _on_main(fn, timeout=60):
    if threading.current_thread() is threading.main_thread():
        return fn()
    done, box = threading.Event(), {}

    def run():
        try:
            box["r"] = fn()
        except Exception as e:
            box["e"] = e
        finally:
            done.set()

    mw.taskman.run_on_main(run)
    if not done.wait(timeout):
        raise TimeoutError("Anki is busy; try again in a moment")
    if "e" in box:
        raise box["e"]
    return box.get("r")


def _call(action, params):
    def fn():
        if mw.col is None:
            raise RuntimeError("Open a profile in Anki first")
        result = core.handle(mw.col, action, params)
        if action in ("answer", "add") and mw.state in ("deckBrowser", "overview"):
            mw.reset()  # keep Anki's own due counts in step
        return result
    return _on_main(fn)


def _import(path):
    def fn():
        try:
            from aqt.import_export.importing import import_file
            import_file(mw, path)
        except ImportError:  # older Anki
            from aqt.importing import importFile
            importFile(mw, path)
    mw.taskman.run_on_main(fn)


def open_recall_aloud():
    global _server
    try:
        if _server is None:
            cfg = mw.addonManager.getConfig(__name__) or {}
            _server = Server(os.path.join(_HERE, "web", "index.html"), _call, _import, int(cfg.get("port", 8766)))
            _server.start()
        webbrowser.open(_server.url)
    except Exception as e:
        showWarning("Recall Aloud could not start: %s" % e)


_action = QAction("Recall Aloud (voice review)", mw)
_action.triggered.connect(open_recall_aloud)
mw.form.menuTools.addAction(_action)
