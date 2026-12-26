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

// TDD Regression 1: YouTube fullscreen(true) must NOT force bare <video> above .ytp-webgl-canvas or controls.
{
  const ytStyleDoc = {
    head: { appendChild(n) { this.node = n; } },
    documentElement: { appendChild(n) { this.node = n; } },
    body: { classList: { add() {}, remove() {} } },
    activeElement: null,
    getElementById(id) { return id === '__cozzy_fs_style' ? (this.head.node || null) : null; },
    createElement(tag) {
      const node = { tagName: tag.toUpperCase(), id: '', textContent: '', remove: () => { this.head.node = null; } };
      return node;
    },
    elementFromPoint: () => null,
    querySelector: sel => sel === '#movie_player' ? { tagName: 'DIV', id: 'movie_player' } : null,
    querySelectorAll: () => [],
  };
  const ytWin = { scrollBy() {} };
  vm.runInNewContext(script, {
    window: ytWin, document: ytStyleDoc, location: { origin: 'https://www.youtube.com' },
    URL, addEventListener() {}, setTimeout() {},
    getComputedStyle: () => ({ overflowX: 'visible', overflowY: 'visible' }),
  });
  ytWin.__cozzy.fullscreen(true);
  const css = ytStyleDoc.head.node?.textContent || '';
  assert.ok(css.includes('#movie_player'), 'YouTube fullscreen CSS must promote #movie_player');
  assert.ok(!/(^|[,\s])video\s*\{[^}]*z-index\s*:\s*2147483647/i.test(css),
    'YouTube fullscreen CSS must NOT slap bare <video> on top of .ytp-webgl-canvas and player controls');
  ytWin.__cozzy.fullscreen(false);
  assert.equal(ytStyleDoc.head.node, null, 'YouTube fullscreen(false) cleans up style node');
  console.log('PASS YouTube fullscreen keeps WebGL 360 canvas and controls above <video>');
}

// TDD Regression 2: Non-YouTube fullscreen(true) promotes the player wrapper (preserving controls) & forwards to iframes.
{
  const classes = new Set();
  const wrapper = {
    tagName: 'DIV',
    className: 'video-js',
    classList: { add: c => classes.add(c), remove: c => classes.delete(c), contains: c => classes.has(c) },
    closest(sel) { return sel.includes('.video-js') ? wrapper : null; },
    getBoundingClientRect: () => ({ left: 0, top: 0, width: 800, height: 450 }),
    children: [{}, {}],
  };
  const videoEl = {
    tagName: 'VIDEO',
    paused: false,
    clientWidth: 800,
    clientHeight: 450,
    parentElement: wrapper,
    closest(sel) { return sel.includes('.video-js') ? wrapper : null; },
    getBoundingClientRect: () => ({ left: 0, top: 0, width: 800, height: 450 }),
    classList: { add() {}, remove() {} },
  };
  const frameMsgs = [];
  const goodFrame = { tagName: 'IFRAME', src: 'https://embed.example/v', getBoundingClientRect: () => ({ left: 0, top: 0 }), contentWindow: { postMessage: m => frameMsgs.push(m) } };
  const nullFrame = { tagName: 'IFRAME', src: 'about:blank', getBoundingClientRect: () => ({ left: 0, top: 0 }), contentWindow: null };
  let styleNode = null;
  const otherDoc = {
    head: { appendChild(n) { styleNode = n; } },
    documentElement: { appendChild(n) { styleNode = n; } },
    body: { classList: { add() {}, remove() {} } },
    activeElement: null,
    getElementById: id => id === '__cozzy_fs_style' ? styleNode : null,
    createElement: tag => ({ tagName: tag.toUpperCase(), id: '', textContent: '', remove() { styleNode = null; } }),
    elementFromPoint: () => null,
    querySelector: () => null,
    querySelectorAll: sel => sel === 'video' ? [videoEl] : (sel === 'iframe' ? [nullFrame, goodFrame] : (sel === '.__cozzy_fs_target' ? (classes.has('__cozzy_fs_target') ? [wrapper] : []) : [])),
  };
  const otherWin = { scrollBy() {} };
  vm.runInNewContext(script, {
    window: otherWin, document: otherDoc, location: { origin: 'https://stream.example' },
    URL, addEventListener() {}, setTimeout() {},
    getComputedStyle: () => ({ overflowX: 'visible', overflowY: 'visible' }),
  });
  otherWin.__cozzy.fullscreen(true);
  assert.ok(classes.has('__cozzy_fs_target'), 'non-YouTube fullscreen promotes player wrapper with controls');
  assert.ok(frameMsgs.some(m => m.act === 'fullscreen' && m.on === true), 'fullscreen(true) skips null contentWindow iframes and forwards to live iframes');
  otherWin.__cozzy.fullscreen(false);
  assert.ok(!classes.has('__cozzy_fs_target'), 'fullscreen(false) removes __cozzy_fs_target class cleanly');
  assert.ok(frameMsgs.some(m => m.act === 'fullscreen' && m.on === false), 'fullscreen(false) forwards exit to live iframes');
  console.log('PASS non-YouTube player fullscreen promotion and safe iframe forwarding');
}

// TDD Regression 3: panBox prioritizes .ytp-webgl-canvas over an earlier small <canvas> in DOM order.
{
  const eventsByEl = new Map();
  const makeTarget = (name, rect) => ({
    name,
    getBoundingClientRect: () => rect,
    dispatchEvent(ev) {
      if (!eventsByEl.has(name)) eventsByEl.set(name, []);
      eventsByEl.get(name).push(ev.type);
      return true;
    },
  });
  const tinyCanvas = makeTarget('tiny-canvas', { left: 0, top: 0, width: 32, height: 32 });
  const webglCanvas = makeTarget('ytp-webgl-canvas', { left: 0, top: 0, width: 1280, height: 720 });
  const panDoc = {
    body: makeTarget('body', { left: 0, top: 0, width: 1280, height: 720 }),
    documentElement: {},
    activeElement: null,
    elementFromPoint: () => null,
    querySelector(sel) {
      if (sel.includes('.ytp-webgl-canvas') && sel.includes('canvas')) return tinyCanvas; // simulates DOM-order querySelector bug
      if (sel === '.ytp-webgl-canvas') return webglCanvas;
      if (sel === 'canvas') return tinyCanvas;
      return null;
    },
    querySelectorAll: sel => sel === '.ytp-webgl-canvas' ? [webglCanvas] : (sel === 'canvas' ? [tinyCanvas, webglCanvas] : []),
  };
  const panWin = {
    scrollBy() {},
    PointerEvent: function(t, o) { this.type = t; Object.assign(this, o); },
    MouseEvent: function(t, o) { this.type = t; Object.assign(this, o); },
  };
  vm.runInNewContext(script, {
    window: panWin, document: panDoc, location: { origin: 'https://www.youtube.com' },
    URL, addEventListener() {}, setTimeout() {},
    PointerEvent: panWin.PointerEvent, MouseEvent: panWin.MouseEvent,
    getComputedStyle: () => ({ overflowX: 'visible', overflowY: 'visible' }),
  });
  panWin.__cozzy.panDrag(-80, 20);
  panWin.__cozzy.panReset();
  assert.ok((eventsByEl.get('ytp-webgl-canvas') || []).length >= 2, 'panDrag must target .ytp-webgl-canvas instead of an earlier tiny canvas');
  assert.equal((eventsByEl.get('tiny-canvas') || []).length, 0, 'tiny unrelated canvas must not receive panDrag events');
  console.log('PASS panDrag prioritizes .ytp-webgl-canvas over unrelated earlier canvases');
}

// TDD Regression 4: mediaSource selects largest playing direct video instead of first tiny/blob preview, and seek(dt) works.
{
  const preview = { currentSrc: 'blob:https://site.example/preview', currentTime: 0, paused: true, clientWidth: 160, clientHeight: 90, duration: 10 };
  const mainVid = { currentSrc: 'https://cdn.example/full_360.mp4', currentTime: 30, paused: false, clientWidth: 1280, clientHeight: 720, duration: 600 };
  const msDoc = {
    body: {}, documentElement: {}, activeElement: null,
    elementFromPoint: () => null,
    querySelector: sel => sel === 'video' ? preview : null,
    querySelectorAll: sel => sel === 'video' ? [preview, mainVid] : [],
  };
  const msWin = { scrollBy() {} };
  vm.runInNewContext(script, {
    window: msWin, document: msDoc, location: { origin: 'https://site.example' },
    URL, addEventListener() {}, setTimeout() {},
    getComputedStyle: () => ({ overflowX: 'visible', overflowY: 'visible' }),
  });
  const picked = JSON.parse(msWin.__cozzy.mediaSource() || 'null');
  assert.equal(picked?.src, 'https://cdn.example/full_360.mp4', 'mediaSource must pick largest playing direct video over earlier blob preview');
  assert.equal(picked?.time, 30);
  assert.equal(typeof msWin.__cozzy.seek, 'function', 'seek API must exist for D-pad seeking in web 360 portal');
  msWin.__cozzy.seek(10);
  assert.equal(mainVid.currentTime, 40, 'seek(+10) advances main video currentTime by 10s');
  msWin.__cozzy.seek(-99);
  assert.equal(mainVid.currentTime, 0, 'seek clamps cleanly at 0');
  console.log('PASS mediaSource selects main direct video and seek(dt) works cleanly');
}

// TDD Regression 5: vrStatus detects .ytp-webgl-canvas on YouTube 360 videos & fullscreen CSS sets touch-action:none.
{
  const glCanvas = {
    tagName: 'CANVAS',
    className: 'ytp-webgl-canvas',
    getBoundingClientRect: () => ({ left: 0, top: 0, width: 1280, height: 720 }),
  };
  let styleNode = null;
  const vrDoc = {
    head: { appendChild(n) { styleNode = n; } },
    documentElement: { appendChild(n) { styleNode = n; } },
    body: {},
    activeElement: null,
    getElementById: id => id === '__cozzy_fs_style' ? styleNode : null,
    createElement: tag => ({ tagName: tag.toUpperCase(), id: '', textContent: '', remove() { styleNode = null; } }),
    elementFromPoint: () => null,
    querySelector: sel => sel === '#movie_player' ? { tagName: 'DIV', id: 'movie_player' } : (sel === '.ytp-webgl-canvas' ? glCanvas : null),
    querySelectorAll: sel => sel === '.ytp-webgl-canvas' ? [glCanvas] : (sel === 'video' ? [{ currentSrc: 'blob:https://www.youtube.com/xyz', paused: false, clientWidth: 1280, clientHeight: 720 }] : []),
  };
  const vrWin = { scrollBy() {} };
  vm.runInNewContext(script, {
    window: vrWin, document: vrDoc, location: { origin: 'https://www.youtube.com' },
    URL, addEventListener() {}, setTimeout() {},
    getComputedStyle: () => ({ overflowX: 'visible', overflowY: 'visible' }),
  });
  assert.equal(typeof vrWin.__cozzy.vrStatus, 'function', 'vrStatus API must exist to detect WebGL 360 videos like BBC Spacewalk');
  const st = JSON.parse(vrWin.__cozzy.vrStatus());
  assert.equal(st.is360, true, 'vrStatus reports is360=true when .ytp-webgl-canvas is present');
  assert.equal(st.width, 1280);
  assert.equal(st.height, 720);
  assert.equal(st.playing, true);
  vrWin.__cozzy.fullscreen(true);
  assert.ok((styleNode?.textContent || '').includes('touch-action:none'), 'YouTube fullscreen CSS must disable touch-action so 360 drags are never stolen');
  vrWin.__cozzy.fullscreen(false);
  console.log('PASS vrStatus detects YouTube 360 WebGL canvas and fullscreen sets touch-action:none');
}

// TDD Regression 6: vrStatus reports is360=false on flat 2D videos (Netflix, normal YouTube, etc.).
{
  const flatDoc = {
    body: {}, documentElement: {}, activeElement: null,
    elementFromPoint: () => null,
    querySelector: () => null,
    querySelectorAll: sel => sel === 'video' ? [{ currentSrc: 'blob:https://www.netflix.com/abc', paused: false, clientWidth: 1280, clientHeight: 720 }] : [],
  };
  const flatWin = { scrollBy() {} };
  vm.runInNewContext(script, {
    window: flatWin, document: flatDoc, location: { origin: 'https://www.netflix.com' },
    URL, addEventListener() {}, setTimeout() {},
    getComputedStyle: () => ({ overflowX: 'visible', overflowY: 'visible' }),
  });
  const st = JSON.parse(flatWin.__cozzy.vrStatus());
  assert.equal(st.is360, false, 'flat 2D video without .ytp-webgl-canvas must report is360=false');
  console.log('PASS vrStatus reports is360=false on flat 2D videos');
}

// TDD Regression 7: Crisp 1080p desktop / 540p mobile WKWebView resolution + built-in YouTube/web ad blocker + HQ request.
{
  assert.ok(source.includes('CGSize(width:1920,height:1080)'), 'desktopSize must be upgraded to 1920x1080 (1080p) for crisp AR/VR clarity');
  assert.ok(source.includes('CGSize(width:960,height:540)'), 'mobileSize must be upgraded to 960x540 (540p) for crisp mobile pages');
  assert.ok(source.includes('WKContentRuleListStore'), 'Web.swift must include native WKContentRuleListStore network ad/tracker blocking');

  let adStyleNode = null;
  let skippedClicked = 0;
  let requestedRange = null;
  let isAdPlaying = true;
  const adVideo = { paused: false, muted: false, playbackRate: 1, duration: 15, currentTime: 2 };
  const skipBtn = { click() { skippedClicked++; } };
  const player = {
    classList: { contains: c => c === 'ad-showing' && isAdPlaying },
    setPlaybackQualityRange(minQ, maxQ) { requestedRange = [minQ, maxQ]; },
  };
  const gl360 = { getBoundingClientRect: () => ({ width: 1920, height: 1080 }) };
  const adDoc = {
    head: { appendChild(n) { adStyleNode = n; } },
    documentElement: { appendChild(n) { adStyleNode = n; } },
    body: {},
    activeElement: null,
    getElementById: id => id === '__cozzy_adblock_style' ? adStyleNode : null,
    createElement: tag => ({ tagName: tag.toUpperCase(), id: '', textContent: '', remove() { adStyleNode = null; } }),
    elementFromPoint: () => null,
    querySelector: sel => {
      if (sel === '#movie_player') return player;
      if (sel === '.ytp-webgl-canvas') return gl360;
      if (sel.includes('skip-ad')) return isAdPlaying ? skipBtn : null;
      if (sel === 'video') return adVideo;
      return null;
    },
    querySelectorAll: sel => sel === 'video' ? [adVideo] : (sel === '.ytp-webgl-canvas' ? [gl360] : []),
  };
  const adWin = { scrollBy() {} };
  vm.runInNewContext(script, {
    window: adWin, document: adDoc, location: { origin: 'https://www.youtube.com', hostname: 'www.youtube.com' },
    URL, addEventListener() {}, setTimeout() {}, setInterval() {},
    getComputedStyle: () => ({ overflowX: 'visible', overflowY: 'visible' }),
  });
  assert.equal(typeof adWin.__cozzy.setAdBlock, 'function', 'setAdBlock API must exist');
  assert.equal(typeof adWin.__cozzy.adSweep, 'function', 'adSweep API must exist');
  assert.equal(typeof adWin.__cozzy.preferQuality, 'function', 'preferQuality API must exist');

  adWin.__cozzy.setAdBlock(true);
  assert.ok((adStyleNode?.textContent || '').includes('ytd-ad-slot-renderer'), 'ad blocker CSS hides YouTube ad slots');
  assert.ok((adStyleNode?.textContent || '').includes('.adsbygoogle'), 'ad blocker CSS hides generic browser ads');

  adWin.__cozzy.adSweep();
  assert.equal(skippedClicked, 1, 'adSweep clicks YouTube Skip Ad button');
  assert.equal(adVideo.muted, true, 'adSweep mutes active ad');
  assert.ok(adVideo.playbackRate >= 8, 'adSweep accelerates active ad');

  // When ad ends, audio and speed MUST restore cleanly so real video plays normally.
  isAdPlaying = false;
  adWin.__cozzy.adSweep();
  assert.equal(adVideo.muted, false, 'adSweep restores user mute state after ad ends');
  assert.equal(adVideo.playbackRate, 1, 'adSweep restores 1x playbackRate after ad ends');

  adWin.__cozzy.setAdBlock(false);
  assert.equal(adStyleNode, null, 'setAdBlock(false) removes ad blocker style cleanly');

  adWin.__cozzy.preferQuality();
  assert.deepEqual(requestedRange, ['hd1440', 'highres'], 'preferQuality requests sharp HD/4K on 360 YouTube videos');
  console.log('PASS 1080p quality upgrade, native+CSS ad blocker, YouTube ad auto-skip/restore, and HQ request');
}
