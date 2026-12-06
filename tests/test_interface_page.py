"""Check interface_tools_gui.html in headless Edge/Chrome with a stub uihtml component.

Run: python -m unittest discover -s tests -p "test_*.py"
"""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

PAGE = Path(__file__).resolve().parents[1] / "tools" / "interface_tools" / "interface_tools_gui.html"

STUB = r"""<script>
addEventListener('load', async () => {
  const L = {}, sent = [], out = [];
  const c = {
    Data: { Source: 's', Project: 'p', Parameters: 'm', Sldd: 'd', SlddLevel: 'warn', Sheets: ['A', 'B', 'C'],
      SelectedSheets: ['A', 'B', 'C'], Unreadable: [], SheetCount: '3', Detail: 'd', Level: '',
      SourceError: '', CanPreview: true, CanGenerate: true,
      Chosen: [false, false, false], Busy: false },
    addEventListener: (n, f) => { L[n] = f; }, sendEventToMATLAB: (n, d) => sent.push([n, d]) };
  const $ = id => document.getElementById(id), ok = (n, v) => out.push((v ? 'PASS ' : 'FAIL ') + n);
  const boxes = () => [...document.querySelectorAll('#rows input')], last = () => sent[sent.length - 1];
  const sheets = () => [...document.querySelectorAll('#sheets input')];
  const push = change => { c.Data = { ...c.Data, ...change }; L.DataChanged(); };
  const settle = () => new Promise(done => setTimeout(done, 400));
  const search = async text => { $('search').value = text; $('search').dispatchEvent(new Event('input')); await settle(); };
  const filter = text => { $('filter').value = text; $('filter').dispatchEvent(new Event('change')); };
  const row = (a, i, s) => ({ Action: a, Interface: i, Property: 'element',
    SourceValue: '<img src=x onerror="window.hacked=1">', TargetValue: 't', Source: 'A:2', Selectable: s });
  try {
    setup(c);
    ok('ready', last()[0] === 'Ready');
    L.Rows({ Data: { Revision: 7, Items: [row('ADD', 'B.x', true), row('REMOVE', 'B.y', true), row('ADD', 'B.z', false)] } });
    ok('rows and read-only box', boxes().length === 3 && boxes()[2].disabled && !boxes()[0].disabled);
    ok('apply starts disabled', $('apply').disabled);
    await search('B.Y');
    ok('search', boxes().length === 1);
    ok('markup stays text', !document.querySelector('#rows img') && !window.hacked);
    boxes()[0].click();
    ok('filtered tick hits own row', JSON.stringify(last()) === '["Tick",{"revision":7,"rows":[2],"value":true}]');
    push({ Chosen: [true, true, false] });
    ok('apply count', $('apply').textContent.includes('(2)') && !$('apply').disabled);
    $('apply').click();
    ok('hidden count', last()[0] === 'Apply' && last()[1].hidden === 1 && last()[1].revision === 7);
    $('tickShown').click();
    ok('select shown only', JSON.stringify(last()[1].rows) === '[2]');
    await search('');
    filter('REMOVE');
    ok('action filter', boxes().length === 1);
    $('tickNone').click();
    ok('clear includes hidden rows', JSON.stringify(last()[1].rows) === '[1,2]' && last()[1].value === false);
    filter('ticked');
    ok('ticked filter', boxes().length === 2);
    push({ Chosen: [false, true, false] });
    ok('untick keeps rows in place', boxes().length === 2 && !boxes()[0].checked && boxes()[1].checked);
    filter('locked');
    ok('read-only filter', boxes().length === 1 && boxes()[0].disabled);
    filter('');
    const first = sheets()[0];
    first.click();
    ok('sheet sends one change', JSON.stringify(last()) === '["Sheet",{"name":"A","value":false}]');
    push({ SelectedSheets: ['B', 'C'] });
    ok('sheet boxes are kept', sheets()[0] === first && !first.checked && sheets()[1].checked);
    $('sheetSearch').value = 'b';
    $('sheetSearch').dispatchEvent(new Event('input'));
    $('noSheets').click();
    ok('clear keeps sheets hidden by the search', JSON.stringify(last()[1].names) === '["C"]');
    $('allSheets').click();
    ok('select keeps sheets hidden by the search', JSON.stringify(last()[1].names) === '["B","C"]');
    $('reload').click();
    ok('reload', last()[0] === 'Reload');
    push({ CanPreview: false, CanGenerate: false, Source: '', SourceError: 'No file', Level: 'error' });
    ok('unusable buttons', $('preview').disabled && $('generate').disabled && $('reload').disabled);
    ok('load error', !$('sourceError').hidden && $('sourceError').textContent === 'No file' && $('logcard').open);
    push({ CanPreview: true, CanGenerate: true, Source: 's', SourceError: '', Level: '' });
    ok('load error clears', $('sourceError').hidden && !$('preview').disabled);
    push({ Busy: true });
    ok('busy disables', $('preview').disabled && $('apply').disabled && boxes()[0].disabled && first.disabled);
    push({ Busy: false, Chosen: [] });
    L.Rows({ Data: { Revision: 8, Items: [] } });
    ok('empty', boxes().length === 0);
    L.Rows({ Data: { Revision: 9, Items: row('ADD', 'B.q', true) } });
    push({ Chosen: true });
    ok('scalar shapes', boxes().length === 1 && boxes()[0].checked);
    L.Rows({ Data: { Revision: 10, Items: [row('PROPERTY_DIFF', 'B.c', true)],
      Skipped: { Interface: 'B.s', Reason: 'Not added: Status is <b>accept</b>', Source: 'A:9' } } });
    push({ Chosen: [false] });
    ok('change label and source', $('rows').rows[0].cells[1].textContent === 'CHANGE' &&
      $('rows').rows[0].cells[6].textContent === 'A:2');
    ok('skipped row has no box', $('rows').rows.length === 2 && boxes().length === 1 &&
      $('rows').rows[1].cells.length === 7 && !document.querySelector('#rows b'));
    $('tickShown').click();
    ok('skipped row is never ticked', JSON.stringify(last()[1].rows) === '[1]');
    filter('locked');
    ok('read-only excludes skipped', $('rows').rows.length === 0);
    filter('SKIPPED');
    ok('skipped filter', $('rows').rows.length === 1 && boxes().length === 0);
    filter('');
    L.LogReset({ Data: [] });
    L.Log({ Data: ['[00:00:00] one'] });
    $('follow').click();
    L.Log({ Data: '[00:00:00] two' });
    ok('paused log', $('log').children.length === 1 && $('status').textContent === 'two');
    $('follow').click();
    ok('log resumes newest first', $('log').children[0].textContent.includes('two'));
    ok('complete', true);
  } catch (error) { ok('exception ' + error.message, false); }
  const pre = document.createElement('pre');
  pre.id = 'result';
  pre.textContent = out.join('\n');
  document.body.append(pre);
});
</script>"""


def find_browser():
    roots = [os.environ.get(name) for name in ("ProgramFiles(x86)", "ProgramFiles", "LOCALAPPDATA")]
    for tail in ("Microsoft/Edge/Application/msedge.exe", "Google/Chrome/Application/chrome.exe"):
        for root in filter(None, roots):
            if (Path(root) / tail).is_file():
                return str(Path(root) / tail)
    return next(filter(None, map(shutil.which, ("msedge", "google-chrome", "chromium"))), None)


class InterfacePageTest(unittest.TestCase):
    def test_page(self):
        browser = find_browser()
        if browser is None:
            message = "Edge or Chrome is required"
            if os.environ.get("INTERFACE_PAGE_REQUIRE_BROWSER") == "1":
                self.fail(message)  # CI sets this so a missing browser cannot pass silently.
            self.skipTest(message)
        with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as folder:
            page = Path(folder) / "page.html"
            page.write_text(PAGE.read_text(encoding="utf-8").replace("</body>", STUB + "</body>"), encoding="utf-8")
            result = subprocess.run(
                [browser, "--headless", "--no-first-run", "--disable-gpu", "--virtual-time-budget=8000",
                 f"--user-data-dir={Path(folder) / 'profile'}", "--dump-dom", page.as_uri()],
                capture_output=True, text=True, encoding="utf-8", timeout=90)
        start = result.stdout.rfind('<pre id="result">')
        self.assertGreaterEqual(start, 0, "The page script did not finish: " + result.stderr[-500:])
        lines = result.stdout[start + len('<pre id="result">'):].split("</pre>")[0].splitlines()
        self.assertEqual([line for line in lines if not line.startswith("PASS ")], [])
        self.assertEqual(lines[-1], "PASS complete")


if __name__ == "__main__":
    unittest.main()
