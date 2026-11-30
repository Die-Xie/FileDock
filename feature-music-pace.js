(() => {
  'use strict';

  // These controls demonstrate sample state only; no player or system setting is accessed.
  const en = document.documentElement.lang.toLowerCase().startsWith('en');
  const text = en ? {
    paceLabel: 'Trigger settings demo', mode: 'Open FileDock', hover: 'Hover', click: 'Click', shortcut: 'Shortcut',
    delay: 'Switch workspace on hover', demo: 'Demo settings', off: 'Off',
    musicLabel: 'Music controls demo, no audio', prev: 'Previous sample track', next: 'Next sample track',
    play: 'Play sample track', pause: 'Pause sample track', playing: 'Playing', paused: 'Paused'
  } : {
    paceLabel: '触发方式模拟设置', mode: '呼出 FileDock', hover: '悬停', click: '点击', shortcut: '快捷键',
    delay: '悬停切换工作区', demo: '模拟设置', off: '关闭',
    musicLabel: '音乐控制模拟，无声音', prev: '上一首示例歌曲', next: '下一首示例歌曲',
    play: '播放示例歌曲', pause: '暂停示例歌曲', playing: '播放中', paused: '已暂停'
  };

  const pace = document.querySelector('.feature-pace .feature-art');
  if (pace) {
    pace.removeAttribute('aria-hidden');
    pace.classList.add('fm-ready');
    pace.innerHTML = `<div class="fm-surface fm-pace" role="group" aria-label="${text.paceLabel}">
      <div class="fm-topline"><span class="fm-window-dots" aria-hidden="true"><i></i><i></i><i></i></span><span>${text.demo}</span></div>
      <div class="fm-pace-body"><div class="fm-row-label">${text.mode}</div>
        <div class="fm-segment" role="group" aria-label="${text.mode}">
          <button type="button" class="fm-mode" data-mode="hover" aria-pressed="true">${text.hover}</button>
          <button type="button" class="fm-mode" data-mode="click" aria-pressed="false">${text.click}</button>
          <button type="button" class="fm-mode" data-mode="shortcut" aria-pressed="false">${text.shortcut}</button>
        </div>
        <div class="fm-delay-line"><label for="fm-hover-delay">${text.delay}</label><output for="fm-hover-delay" class="fm-delay-value">120 ms</output></div>
        <input id="fm-hover-delay" class="fm-delay" type="range" min="0" max="500" step="1" value="120" aria-label="${text.delay}">
      </div>
    </div>`;
    const modes = [...pace.querySelectorAll('.fm-mode')];
    modes.forEach((button) => button.addEventListener('click', () => {
      modes.forEach((item) => item.setAttribute('aria-pressed', String(item === button)));
    }));
    const slider = pace.querySelector('.fm-delay');
    const value = pace.querySelector('.fm-delay-value');
    const syncDelay = () => { value.textContent = slider.value === '0' ? `${text.off} · 0 ms` : `${slider.value} ms`; };
    slider.addEventListener('input', syncDelay);
    syncDelay();
  }

  const music = document.querySelector('.feature-music .feature-art');
  if (music) {
    music.removeAttribute('aria-hidden');
    music.classList.add('fm-ready');
    music.classList.remove('art-music');
    const tracks = [
      { title: 'Morning Light', artist: 'Demo Playlist' },
      { title: 'A Quiet Afternoon', artist: 'Demo Playlist' },
      { title: 'Between the Pages', artist: 'Demo Playlist' }
    ];
    let index = 0;
    let playing = false;
    music.innerHTML = `<div class="fm-surface fm-player" role="group" aria-label="${text.musicLabel}">
      <div class="fm-player-head"><span class="fm-note" aria-hidden="true">♫</span><div class="fm-track"><strong class="fm-track-title"></strong><span class="fm-track-artist"></span></div><span class="fm-track-status" aria-live="polite"></span></div>
      <div class="fm-player-controls"><button type="button" class="fm-prev" aria-label="${text.prev}" title="${text.prev}"><span aria-hidden="true">◀</span></button><button type="button" class="fm-play" aria-label="${text.play}" title="${text.play}"><span aria-hidden="true">▶</span></button><button type="button" class="fm-next" aria-label="${text.next}" title="${text.next}"><span aria-hidden="true">▶</span></button></div>
    </div>`;
    const title = music.querySelector('.fm-track-title');
    const artist = music.querySelector('.fm-track-artist');
    const status = music.querySelector('.fm-track-status');
    const play = music.querySelector('.fm-play');
    function syncTrack() {
      title.textContent = tracks[index].title;
      artist.textContent = tracks[index].artist;
      status.textContent = playing ? text.playing : text.paused;
      play.setAttribute('aria-label', playing ? text.pause : text.play);
      play.setAttribute('title', playing ? text.pause : text.play);
      play.firstElementChild.textContent = playing ? 'Ⅱ' : '▶';
    }
    music.querySelector('.fm-prev').addEventListener('click', () => { index = (index + tracks.length - 1) % tracks.length; syncTrack(); });
    music.querySelector('.fm-next').addEventListener('click', () => { index = (index + 1) % tracks.length; syncTrack(); });
    play.addEventListener('click', () => { playing = !playing; syncTrack(); });
    syncTrack();
  }
})();
