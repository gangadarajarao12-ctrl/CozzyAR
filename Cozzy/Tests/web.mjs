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

// Clicking external-app scheme links (intent://, youtube://) must stay in-app instead of opening external apps.
let prevented = false, navigatedTo = '';
const extAnchor = {
  tagName: 'A',
  href: 'intent://www.youtube.com/watch?v=abc#Intent;scheme=https;end',
  target: '_blank',
  closest: () => extAnchor,
  dispatchEvent(ev) { if (ev.defaultPrevented) prevented = true; return !ev.defaultPrevented; },
};
const navWin = { scrollBy() {}, location: { assign: u => { navigatedTo = u; } }, PointerEvent: function(t, o) { this.type = t; Object.assign(this, o); }, MouseEvent: function(t, o) { this.type = t; Object.assign(this, o); } };
vm.runInNewContext(script, {
  window: navWin,
  document: { elementFromPoint: () => extAnchor, activeElement: null, body: {}, documentElement: {}, querySelectorAll: () => [] },
  location: { origin: 'https://www.youtube.com', assign: u => { navigatedTo = u; } },
  URL, addEventListener() {}, setTimeout() {}, PointerEvent: navWin.PointerEvent, MouseEvent: navWin.MouseEvent,
  getComputedStyle: () => ({ overflowX: 'visible', overflowY: 'visible' }),
});
navWin.__cozzy.tap(10, 10);
assert.equal(navigatedTo, 'https://www.youtube.com/watch?v=abc', 'intent:// external app link must resolve in-app to https://');
console.log('PASS external app link stays inside Cozzy webview');

// Clicking nested SVG/overlay child inside a <button> or YouTube fullscreen control resolves interactive target cleanly.
let childClicked = 0, fsPosted = 0;
const btnTarget = {
  tagName: 'BUTTON',
  closest: sel => sel.includes('button') ? btnTarget : null,
  matches: sel => !sel.includes('ytp-fullscreen') && sel.includes('button'),
  dispatchEvent(ev) { if (ev.type === 'click') childClicked++; return true; },
};
const innerSvg = {
  tagName: 'SVG',
  parentElement: btnTarget,
  closest: sel => sel.includes('button') ? btnTarget : null,
  matches: () => false,
  dispatchEvent() { return true; },
};
const fsButton = {
  tagName: 'BUTTON',
  className: 'ytp-fullscreen-button ytp-button',
  getAttribute: n => n === 'aria-label' ? 'Full screen (f)' : null,
  closest: sel => (sel.includes('ytp-fullscreen') || sel.includes('button')) ? fsButton : null,
  matches: sel => sel.includes('ytp-fullscreen') || sel.includes('button'),
  dispatchEvent() { return true; },
};
let pickTarget = innerSvg, appendedStyle = null, removedStyle = false;
const headEl = { appendChild(node) { appendedStyle = node; } };
const docTree = {
  head: headEl,
  documentElement: headEl,
  body: {},
  activeElement: null,
  getElementById: id => id === '__cozzy_fs_style' ? (removedStyle ? null : appendedStyle) : null,
  createElement: tag => ({ tagName: tag.toUpperCase(), id: '', textContent: '', remove() { removedStyle = true; appendedStyle = null; } }),
  elementFromPoint: () => pickTarget,
  querySelector: sel => sel.includes('#movie_player') ? dragPlayer : null,
  querySelectorAll: () => [],
};
const dragEvents = [];
const dragPlayer = {
  tagName: 'DIV',
  id: 'movie_player',
  getBoundingClientRect: () => ({ left: 0, top: 0, width: 1280, height: 720 }),
  dispatchEvent(ev) { dragEvents.push({ type: ev.type, x: ev.clientX, y: ev.clientY, buttons: ev.buttons, which: ev.which, movementX: ev.movementX }); return true; },
};
let mockVideo = null;
docTree.querySelector = sel => sel.includes('#movie_player') ? dragPlayer : (sel.includes('video') ? mockVideo : null);
const interactWin = {
  scrollBy() {},
  PointerEvent: function(t, o) { this.type = t; Object.assign(this, o); },
  MouseEvent: function(t, o) { this.type = t; Object.assign(this, o); },
};
vm.runInNewContext(script, {
  window: interactWin,
  document: docTree,
  location: { origin: 'https://www.youtube.com', assign() {} },
  webkit: { messageHandlers: { cozzy: { postMessage(m) { if (m === 'fullscreen') fsPosted++; } } } },
  URL, addEventListener() {}, setTimeout() {},
  PointerEvent: interactWin.PointerEvent, MouseEvent: interactWin.MouseEvent,
  getComputedStyle: () => ({ overflowX: 'visible', overflowY: 'visible' }),
});
interactWin.__cozzy.tap(100, 100);
assert.equal(childClicked, 1, 'clicking an inner SVG must unwrap and trigger its enclosing button');
console.log('PASS nested overlay/SVG tap resolves enclosing interactive button');

pickTarget = fsButton;
interactWin.__cozzy.tap(1200, 690);
assert.equal(fsPosted, 1, 'tapping YouTube fullscreen button must notify Cozzy stereo fullscreen');
interactWin.__cozzy.fullscreen(true);
assert.ok(appendedStyle && appendedStyle.textContent.includes('#movie_player'), 'fullscreen(true) injects reversible stereo video fill CSS');
interactWin.__cozzy.fullscreen(false);
assert.equal(appendedStyle, null, 'fullscreen(false) removes injected CSS cleanly');
console.log('PASS YouTube fullscreen button interception and reversible stereo fill');

// Continuous pointer drag & 360 panDrag for scrubbing / rotating 360 videos.
pickTarget = dragPlayer;
dragEvents.length = 0;
interactWin.__cozzy.dragDown(640, 360);
interactWin.__cozzy.dragMove(700, 350);
interactWin.__cozzy.dragUp(700, 350);
assert.ok(dragEvents.some(e => e.type === 'pointerdown') && dragEvents.some(e => e.type === 'pointermove' && e.x === 700) && dragEvents.some(e => e.type === 'pointerup'),
  'dragDown/dragMove/dragUp must emit continuous pointer events');
dragEvents.length = 0;
interactWin.__cozzy.panDrag(-120, 40);
interactWin.__cozzy.panDrag(-120, 40);
interactWin.__cozzy.panReset();
assert.ok(dragEvents.some(e => e.type === 'pointerdown') && dragEvents.filter(e => e.type === 'pointermove').length >= 2 && dragEvents.some(e => e.type === 'pointerup'),
  'panDrag/panReset must drive continuous 360 camera drag and release cleanly');
assert.ok(dragEvents.some(e => e.type === 'mousemove' && e.which === 1 && e.movementX === -120),
  'panDrag must supply which=1 and movementX for YouTube WebGL camera');
console.log('PASS web drag and 360 panDrag event pipeline');

// Direct MP4/HLS video URL extraction skips MSE blob: URLs cleanly.
mockVideo = { currentSrc: 'https://cdn.example/vr360.mp4', currentTime: 12.5, paused: false, pause() { this.paused = true; } };
const direct = JSON.parse(interactWin.__cozzy.mediaSource());
assert.equal(direct.src, 'https://cdn.example/vr360.mp4');
assert.equal(direct.time, 12.5);
mockVideo = { currentSrc: 'blob:https://www.youtube.com/1234', currentTime: 5, paused: false };
assert.equal(interactWin.__cozzy.mediaSource(), null, 'blob: MSE streams must not pretend to be direct AVPlayer URLs');
console.log('PASS direct VR media URL extraction rejects MSE blob URLs');
