(() => {
  'use strict';

  // This is a self-contained visual demo; no player, files or audio are accessed.
  const mount = document.getElementById('interactive-mock');
  const music = mount && mount.querySelector('.fd-music');
  const footer = mount && mount.querySelector('.fd-footer');
  if (!music || !footer) return;
  const en = mount.dataset.lang === 'en';
  const t = en ? {
    label: 'Music demo, no sound', open: 'Open music controls', close: 'Close music controls',
    previous: 'Previous sample track', next: 'Next sample track',
    play: 'Play sample track', pause: 'Pause sample track',
    playing: 'Playing', paused: 'Paused', silent: 'Demo · no sound'
  } : {
    label: '音乐模拟，无声音', open: '打开音乐控制', close: '关闭音乐控制',
    previous: '上一首示例歌曲', next: '下一首示例歌曲',
    play: '播放示例歌曲', pause: '暂停示例歌曲',
    playing: '播放中', paused: '已暂停', silent: '模拟 · 无声音'
  };
  const tracks = [
    {title: 'Morning Light', artist: 'Demo Playlist'},
    {title: 'A Quiet Afternoon', artist: 'Demo Playlist'},
    {title: 'Between the Pages', artist: 'Demo Playlist'}
  ];
  let index = 0;
  let playing = false;
  let pinned = false;
  let hovered = false;
  let focused = false;
  let suppressNextFocus = false;

  music.removeAttribute('aria-hidden');
  music.classList.add('fd-music-ready');
  music.innerHTML = `<button type="button" class="fd-music-trigger" aria-expanded="false" aria-controls="fd-music-controls" aria-label="${t.open}"><span class="fd-music-note" aria-hidden="true">♪</span><span class="fd-music-now"><span class="fd-music-title"></span><span class="fd-music-artist"></span></span></button>
    <div id="fd-music-controls" class="fd-music-popover" role="group" aria-label="${t.label}"><div class="fd-music-meta"><span class="fd-music-caption">${t.silent}</span><span class="fd-music-status" aria-live="polite"></span></div><div class="fd-music-actions"><button type="button" class="fd-music-prev" aria-label="${t.previous}" title="${t.previous}"><span aria-hidden="true">◀</span></button><button type="button" class="fd-music-play" aria-label="${t.play}" title="${t.play}"><span aria-hidden="true">▶</span></button><button type="button" class="fd-music-next" aria-label="${t.next}" title="${t.next}"><span aria-hidden="true">▶</span></button></div></div>`;
  const trigger = music.querySelector('.fd-music-trigger');
  const title = music.querySelector('.fd-music-title');
  const artist = music.querySelector('.fd-music-artist');
  const status = music.querySelector('.fd-music-status');
  const play = music.querySelector('.fd-music-play');
  const mobile = document.createElement('button');
  mobile.type = 'button';
  mobile.className = 'fd-music-mobile';
  mobile.setAttribute('aria-label', t.open);
  mobile.setAttribute('aria-expanded', 'false');
  mobile.setAttribute('aria-controls', 'fd-music-controls');
  mobile.textContent = '♪';
  footer.prepend(mobile);
  const panel = mount.querySelector('.fd-panel');
  // Leave the controls' original tab stops intact: the panel's mutation
  // observer records and disables newly inserted controls while collapsed,
  // then restores their original values when the panel opens.

  function stopAutoDemo() {
    const auto = mount.querySelector('.fd-auto');
    if (auto && auto.getAttribute('aria-pressed') === 'true') auto.click();
  }
  function syncOpen() {
    const open = pinned || hovered || focused;
    music.classList.toggle('fd-music-open', open);
    trigger.setAttribute('aria-expanded', String(open));
    trigger.setAttribute('aria-label', open ? t.close : t.open);
    mobile.setAttribute('aria-expanded', String(open));
    mobile.setAttribute('aria-label', open ? t.close : t.open);
  }
  function syncTrack() {
    const track = tracks[index];
    title.textContent = track.title;
    artist.textContent = ` · ${track.artist}`;
    status.textContent = playing ? t.playing : t.paused;
    play.setAttribute('aria-label', playing ? t.pause : t.play);
    play.setAttribute('title', playing ? t.pause : t.play);
    play.firstElementChild.textContent = playing ? 'Ⅱ' : '▶';
  }
  function activateToggle(event) {
    event.preventDefault();
    event.stopPropagation();
    stopAutoDemo();
    pinned = !pinned;
    // A deliberate click closes the overlay even if the pointer or focus remains.
    if (!pinned) { hovered = false; focused = false; }
    syncOpen();
  }
  trigger.addEventListener('click', activateToggle);
  mobile.addEventListener('click', activateToggle);
  music.querySelector('.fd-music-prev').addEventListener('click', (event) => {
    event.stopPropagation(); stopAutoDemo(); index = (index + tracks.length - 1) % tracks.length; syncTrack();
  });
  music.querySelector('.fd-music-next').addEventListener('click', (event) => {
    event.stopPropagation(); stopAutoDemo(); index = (index + 1) % tracks.length; syncTrack();
  });
  play.addEventListener('click', (event) => {
    event.stopPropagation(); stopAutoDemo(); playing = !playing; syncTrack();
  });
  music.addEventListener('pointerenter', (event) => {
    if (event.pointerType !== 'mouse' && event.pointerType !== 'pen') return;
    hovered = true; syncOpen();
  });
  music.addEventListener('pointerleave', (event) => {
    if (event.pointerType !== 'mouse' && event.pointerType !== 'pen') return;
    hovered = false; syncOpen();
  });
  music.addEventListener('focusin', () => {
    if (suppressNextFocus) { suppressNextFocus = false; return; }
    focused = true; syncOpen();
  });
  music.addEventListener('focusout', (event) => {
    if (!event.relatedTarget || !music.contains(event.relatedTarget)) { focused = false; syncOpen(); }
  });
  function closeOnEscape(event) {
    if (event.key !== 'Escape' || !music.classList.contains('fd-music-open')) return;
    event.preventDefault(); event.stopPropagation();
    pinned = false; hovered = false; focused = false; syncOpen();
    // Restore focus to whichever trigger can actually be seen at this viewport.
    const target = mobile.getClientRects().length ? mobile : trigger;
    suppressNextFocus = target === trigger && document.activeElement !== target;
    target.focus();
  }
  music.addEventListener('keydown', closeOnEscape);
  mobile.addEventListener('keydown', closeOnEscape);
  if (panel && typeof MutationObserver === 'function') {
    new MutationObserver(() => {
      if (panel.getAttribute('aria-hidden') !== 'true') return;
      pinned = false; hovered = false; focused = false; suppressNextFocus = false; syncOpen();
    }).observe(panel, {attributes: true, attributeFilter: ['aria-hidden']});
  }
  syncTrack();
  syncOpen();
})();
