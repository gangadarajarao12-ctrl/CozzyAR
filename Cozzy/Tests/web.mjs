import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';

// Exercise the actual injected bridge without loading a third-party page.
const source = readFileSync(new URL('../App/Web.swift', import.meta.url), 'utf8');
const script = source.split('private static let script = """')[1].split('"""')[0];
function bridge(target) {
  const messages = [], outerScrolls = [];
  const window = { scrollBy: (...args) => outerScrolls.push(args) };
  const document = { elementFromPoint: () => target, body: {}, documentElement: {} };
  if (target?.tagName === 'IFRAME') {
    target.contentWindow = { postMessage: m => messages.push(m) };
    target.getBoundingClientRect = () => ({ left: 12, top: 20 });
  }
  vm.runInNewContext(script, {
    window, document, addEventListener() {},
    getComputedStyle: () => ({ overflowX: 'visible', overflowY: 'visible' }),
  });
  return { api: window.__cozzy, messages, outerScrolls };
}
const outer = bridge(null);
outer.api.scroll(50, 60, 0, 40);
assert.deepEqual(outer.outerScrolls, [[0, 40]]);
console.log('PASS ordinary page scroll reaches the outer page');
const embedded = bridge({ tagName: 'IFRAME' });
embedded.api.scroll(50, 60, 0, 40);
assert.equal(embedded.messages.length, 1);
assert.equal(embedded.messages[0].x, 38);
assert.equal(embedded.messages[0].y, 40);
assert.equal(embedded.messages[0].dy, 40);
assert.equal(embedded.outerScrolls.length, 0, 'an embedded page scroll must not also move the outer page');
console.log('PASS embedded page scroll stays in the embedded page');
