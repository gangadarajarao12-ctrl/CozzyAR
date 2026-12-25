import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';

// Exercise the actual injected bridge without loading a third-party page.
const source = readFileSync(new URL('../App/Web.swift', import.meta.url), 'utf8');
const script = source.split('private static let script = """')[1].split('"""')[0];
function bridge(target, origin = 'https://app.example') {
  const messages = [], outerScrolls = [];
  const window = { scrollBy: (...args) => outerScrolls.push(args) };
  const document = {
    elementFromPoint: () => target,
    activeElement: null,
    body: {},
    documentElement: {},
    querySelectorAll: (sel) => sel === 'iframe' && target?.tagName === 'IFRAME' ? [target] : [],
  };
  if (target?.tagName === 'IFRAME') {
    target.contentWindow = { postMessage: (m, to) => messages.push({ m, to }) };
    target.getBoundingClientRect = () => ({ left: 12, top: 20 });
  }
  vm.runInNewContext(script, {
    window, document, location: { origin }, URL, addEventListener() {},
    getComputedStyle: () => ({ overflowX: 'visible', overflowY: 'visible' }),
  });
  return { api: window.__cozzy, messages, outerScrolls };
}
const outer = bridge(null);
outer.api.scroll(50, 60, 0, 40);
assert.deepEqual(outer.outerScrolls, [[0, 40]]);
console.log('PASS ordinary page scroll reaches the outer page');
const embedded = bridge({ tagName: 'IFRAME', src: 'https://player.example/embed' });
embedded.api.scroll(50, 60, 0, 40);
assert.equal(embedded.messages.length, 1);
assert.equal(embedded.messages[0].m.x, 38);
assert.equal(embedded.messages[0].m.y, 40);
assert.equal(embedded.messages[0].m.dy, 40);
assert.equal(embedded.outerScrolls.length, 0, 'an embedded page scroll must not also move the outer page');
console.log('PASS embedded page scroll stays in the embedded page');
const crossFill = bridge({ tagName: 'IFRAME', src: 'https://other.example/login' }, 'https://app.example');
crossFill.api.fill('typed-secret');
assert.equal(crossFill.messages.length, 0, 'typed text must not be posted to cross-origin iframes');
console.log('PASS cross-origin iframe never receives typed fill text');
const sameFill = bridge({ tagName: 'IFRAME', src: 'https://app.example/search' }, 'https://app.example');
sameFill.api.fill('anime');
assert.equal(sameFill.messages.length, 1, 'same-origin iframe should receive typed fill text');
assert.equal(sameFill.messages[0].to, 'https://app.example', 'same-origin fill must use explicit origin');
console.log('PASS same-origin iframe fill uses explicit origin');
