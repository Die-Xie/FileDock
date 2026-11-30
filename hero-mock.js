(() => {
  'use strict';
  const mount = document.getElementById('interactive-mock');
  if (!mount) return;
  const tour = mount.closest('.hero-tour');
  if (!tour) return;
  const en = mount.dataset.lang === 'en';
  const t = en ? {
    label:'Interactive FileDock demo', pause:'Pause demo', play:'Play demo',
    projects:'Projects', inspiration:'Inspiration', everyday:'Everyday', favorites:'Favorites', staging:'Staging',
    search:'Search current folder', grid:'Grid view', list:'List view', add:'Add to staging', empty:'No sample items yet',
    stagehint:'References only · clearing staging will not delete originals', status:'Sample files · no access to your Mac',
    staged:'Added to staging', drag:'Drag to a workspace, favorites or staging', items:'items', files:'files', select:'Select a file',
    folder:'Folder', pdf:'PDF document', image:'Image', text:'Text document', openPanel:'Open simulated FileDock panel', closePanel:'Close simulated FileDock panel',
    addFavorite:'Add to favorites', addedFavorite:'Added to favorites', copied:'Copied to workspace', copyTo:'Copy to…', back:'Back', searchLabel:'Search sample files', release:'Release to copy or add',
    quickLook:'Quick Look · sample preview', closePreview:'Close preview', previewAlt:'Sample preview', recent:'Recent', filterAll:'All', filterNone:'Untagged', filterLabel:'Filter by color tag', tagged:'Color tag added', refresh:'Refresh sample view', pin:'Pin sample panel', unpin:'Unpin sample panel', settings:'Demo settings', showColors:'Show color filters', red:'Red', orange:'Orange', yellow:'Yellow', green:'Green', blue:'Blue', purple:'Purple', gray:'Gray'
  } : {
    label:'FileDock 交互式演示', pause:'暂停演示', play:'播放演示',
    projects:'项目资料', inspiration:'灵感收集', everyday:'日常', favorites:'收藏', staging:'暂存区',
    search:'搜索当前文件夹', grid:'网格视图', list:'列表视图', add:'加入暂存', empty:'这里还没有示例文件',
    stagehint:'仅保存引用 · 清空暂存不会删除原文件', status:'示例文件 · 不访问你的 Mac',
    staged:'已加入暂存', drag:'拖到工作区、收藏或暂存', items:'个项目', files:'个项目', select:'选择一个文件',
    folder:'文件夹', pdf:'PDF 文稿', image:'图片', text:'文本文稿', openPanel:'展开 FileDock 模拟面板', closePanel:'收起 FileDock 模拟面板',
    addFavorite:'加入收藏', addedFavorite:'已加入收藏', copied:'已复制到工作区', copyTo:'复制到…', back:'返回', searchLabel:'搜索示例文件', release:'松开以复制或添加',
    quickLook:'快速查看 · 示例预览', closePreview:'关闭预览', previewAlt:'示例预览', recent:'最近使用', filterAll:'全部', filterNone:'无标签', filterLabel:'按颜色标签筛选', tagged:'已添加颜色标签', refresh:'刷新示例视图', pin:'固定模拟面板', unpin:'取消固定模拟面板', settings:'演示设置', showColors:'显示颜色标签筛选', red:'红色', orange:'橙色', yellow:'黄色', green:'绿色', blue:'蓝色', purple:'紫色', gray:'灰色'
  };
  const data = [
    {id:'assets', group:'projects', type:'folder', zh:'设计素材', en:'Design assets'},
    {id:'refs', group:'projects', type:'folder', zh:'参考资料', en:'References'},
    {id:'plan', group:'projects', type:'folder', zh:'本周计划', en:'This week'},
    {id:'proposal', group:'projects', type:'pdf', zh:'产品方案.pdf', en:'Product brief.pdf'},
    {id:'notes', group:'projects', type:'text', zh:'项目笔记.md', en:'Project notes.md'},
    {id:'scene', group:'projects', type:'image', zh:'界面灵感.png', en:'Inspiration.png'},
    {id:'spec', group:'projects', type:'pdf', zh:'设计规范.pdf', en:'Design guide.pdf'},
    {id:'idea', group:'inspiration', type:'image', zh:'海边的光.png', en:'Coastal light.png'},
    {id:'colors', group:'inspiration', type:'folder', zh:'配色参考', en:'Color studies'},
    {id:'draft', group:'inspiration', type:'pdf', zh:'视觉草稿.pdf', en:'Visual draft.pdf'},
    {id:'reading', group:'inspiration', type:'text', zh:'灵感摘录.md', en:'Ideas.md'},
    {id:'journal', group:'everyday', type:'folder', zh:'生活记录', en:'Journal'},
    {id:'todo', group:'everyday', type:'text', zh:'待办清单.txt', en:'To-do.txt'},
    {id:'archive', group:'everyday', type:'folder', zh:'归档', en:'Archive'},
    {id:'asset-guide',group:'projects',parent:'assets',type:'pdf',zh:'视觉指南.pdf',en:'Visual guide.pdf'},
    {id:'asset-image',group:'projects',parent:'assets',type:'image',zh:'参考图片.png',en:'Reference.png'},
    {id:'ref-note',group:'projects',parent:'refs',type:'text',zh:'阅读笔记.md',en:'Reading notes.md'}
  ];
  const labels = {projects:t.projects, inspiration:t.inspiration, everyday:t.everyday, favorites:t.favorites, staging:t.staging, recent:t.recent};
  const name = (item) => en ? item.en : item.zh;
  const icon = {
    folder:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M3.2 6.9V5.8c0-.7.6-1.3 1.4-1.3h5l1.9 2h7.9c.8 0 1.4.6 1.4 1.4v10.3c0 .7-.6 1.3-1.4 1.3H4.6c-.8 0-1.4-.6-1.4-1.3z"/></svg>',
    recent:'<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="8.5"/><path d="M12 7v5h-3"/></svg>',
    projects:'<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="4" y="4" width="16" height="16" rx="4" stroke-dasharray="3 2"/></svg>',
    inspiration:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3v11m-4-4 4 4 4-4M5 12l-2 3v4h18v-4l-2-3"/></svg>',
    everyday:'<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="3" y="4" width="18" height="13" rx="2"/><path d="M12 17v3m-4 0h8"/></svg>',
    refresh:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M19 7v-4m0 4h-4M19 7a8 8 0 1 0 1 8"/></svg>',
    pin:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M8 3h8l-1 6 3 4v2H6v-2l3-4zM12 15v6"/></svg>',
    gear:'<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="3"/><path d="M10 2h4l.6 2.3 2 .8 2-1.2 2.8 2.8-1.2 2 .8 2L23 11v3l-2.2.6-.8 2 1.2 2-2.8 2.8-2-1.2-2 .8L14 23h-4l-.6-2.1-2-.8-2 1.2-2.8-2.8 1.2-2-.8-2L1 14v-3l2.1-.6.8-2-1.2-2 2.8-2.8 2 1.2 2-.8z"/></svg>',
    star:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="m12 3 2.7 5.6 6.1.9-4.4 4.3 1 6.1-5.4-2.9-5.4 2.9 1-6.1-4.4-4.3 6.1-.9z"/></svg>',
    tray:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="m3.5 12 3.6-6.6h9.8l3.6 6.6v6.2c0 .8-.6 1.4-1.4 1.4H4.9c-.8 0-1.4-.6-1.4-1.4zM3.7 12h5l1.2 2.5h4.2l1.2-2.5h5"/></svg>',
    grid:'<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="4" y="4" width="6" height="6" rx="1"/><rect x="14" y="4" width="6" height="6" rx="1"/><rect x="4" y="14" width="6" height="6" rx="1"/><rect x="14" y="14" width="6" height="6" rx="1"/></svg>',
    list:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M9 6h11M9 12h11M9 18h11M4 6h.1M4 12h.1M4 18h.1"/></svg>'
  };
  const tabButton=(key) => `<button class="fd-tab" type="button" data-tab="${key}" aria-label="${labels[key]}" title="${labels[key]}" aria-pressed="false">${icon[key]}<span>${labels[key]}</span></button>`;
  const colorNames=['red','orange','yellow','green','blue','purple','gray'];
  const filterButton=(value) => `<button class="fd-color-button${value==='all'?' active':''}" type="button" data-filter="${value}" aria-label="${value==='all'?t.filterAll:value==='none'?t.filterNone:t[value]}" title="${value==='all'?t.filterAll:value==='none'?t.filterNone:t[value]}" aria-pressed="${value==='all'}">${value==='all'?`<span class="fd-color-all">${t.filterAll}</span>`:`<span class="fd-color-dot" aria-hidden="true"></span>`}</button>`;
  mount.innerHTML = `<div class="fd-desktop" role="region" aria-label="${t.label}">
    <div class="fd-menubar" aria-hidden="true"><strong>FileDock</strong><span class="fd-menubar-right">◒ &nbsp; ◔ &nbsp; ▰ &nbsp; 10:24</span></div><button class="fd-notch" type="button" aria-label="${t.openPanel}" aria-expanded="false"><i aria-hidden="true"></i></button>
    <div class="fd-panel"><div class="fd-header"><div class="fd-tabs">${tabButton('projects')}${tabButton('inspiration')}${tabButton('everyday')}</div>
      <div class="fd-music" aria-hidden="true">Morning Light <span>· Demo Playlist</span></div>
      <div class="fd-shortcuts"><button class="fd-shortcut" type="button" data-tab="recent" aria-label="${t.recent}" title="${t.recent}" aria-pressed="false">${icon.recent}</button><button class="fd-shortcut" type="button" data-tab="favorites" aria-label="${t.favorites}" title="${t.favorites}" aria-pressed="false">${icon.star}</button><button class="fd-shortcut fd-stage-target" type="button" data-tab="staging" aria-label="${t.staging}" title="${t.staging}" aria-pressed="false">${icon.tray}<span class="fd-badge" hidden>0</span></button><span class="fd-plus" aria-hidden="true">＋</span><button class="fd-shortcut fd-close" type="button" aria-label="${t.closePanel}" title="${t.closePanel}" hidden>×</button></div></div>
      <div class="fd-toolbar"><button class="fd-back fd-back-button" type="button" data-action="back" aria-label="${t.back}" title="${t.back}" disabled>‹</button><span class="fd-back" aria-hidden="true">›</span><strong class="fd-location"></strong><div class="fd-toolbar-right"><label class="fd-search">⌕ <input type="search" aria-label="${t.searchLabel}" placeholder="${t.search}"></label><div class="fd-views"><button type="button" data-view="grid" aria-label="${t.grid}" title="${t.grid}" aria-pressed="true">${icon.grid}</button><button type="button" data-view="list" aria-label="${t.list}" title="${t.list}" aria-pressed="false">${icon.list}</button></div></div></div>
      <div class="fd-stage-hint" hidden>${t.stagehint}</div><div class="fd-files" role="group" aria-label="${t.label}"></div>
      <div class="fd-footer"><div class="fd-color-filter" role="group" aria-label="${t.filterLabel}">${filterButton('all')}${colorNames.map(filterButton).join('')}${filterButton('none')}</div><span class="fd-context">${t.status}</span><span class="fd-count"></span><select class="fd-copy-select" aria-label="${t.copyTo}" disabled><option value="">${t.copyTo}</option><option value="projects">${t.projects}</option><option value="inspiration">${t.inspiration}</option><option value="everyday">${t.everyday}</option></select><button class="fd-add fd-favorite-add" type="button" disabled>${t.addFavorite}</button><button class="fd-add fd-stage-add" type="button" disabled>${t.add} <span aria-hidden="true">↗</span></button><button class="fd-utility fd-refresh" type="button" aria-label="${t.refresh}" title="${t.refresh}">${icon.refresh}</button><button class="fd-utility fd-pin" type="button" aria-label="${t.pin}" title="${t.pin}" aria-pressed="false">${icon.pin}</button><div class="fd-settings-wrap"><button class="fd-utility fd-settings-button" type="button" aria-label="${t.settings}" title="${t.settings}" aria-controls="fd-demo-settings" aria-expanded="false">${icon.gear}</button><div class="fd-settings-panel" id="fd-demo-settings" role="group" aria-label="${t.settings}" hidden><button class="fd-settings-toggle" type="button" aria-pressed="true">${t.showColors}</button></div></div></div>
      <div class="fd-quicklook" role="dialog" aria-modal="true" aria-label="${t.quickLook}" hidden><div class="fd-quicklook-header"><button class="fd-quicklook-close" type="button" aria-label="${t.closePreview}">×</button><strong class="fd-quicklook-title"></strong><span>${t.quickLook}</span></div><div class="fd-quicklook-content"><img class="fd-quicklook-image" alt="${t.previewAlt}"></div></div></div>
    <div class="fd-demo-bar"><button class="fd-auto" type="button" aria-pressed="true"><span aria-hidden="true">Ⅱ</span> <span class="fd-auto-label">${t.pause}</span></button></div><span class="fd-cursor" aria-hidden="true">➤</span>
    <div class="fd-announcement" aria-live="polite" aria-atomic="true"></div></div>`;
  const root=mount.querySelector('.fd-desktop');
  const notch=mount.querySelector('.fd-notch');
  const panel=mount.querySelector('.fd-panel');
  const fileBox=mount.querySelector('.fd-files');
  const location=mount.querySelector('.fd-location');
  const count=mount.querySelector('.fd-count');
  const hint=mount.querySelector('.fd-stage-hint');
  const add=mount.querySelector('.fd-stage-add');
  const favoriteAdd=mount.querySelector('.fd-favorite-add');
  const copySelect=mount.querySelector('.fd-copy-select');
  const back=mount.querySelector('.fd-back-button');
  const search=mount.querySelector('.fd-search input');
  const context=mount.querySelector('.fd-context');
  const badge=mount.querySelector('.fd-badge');
  const stageTarget=mount.querySelector('.fd-stage-target');
  const auto=mount.querySelector('.fd-auto');
  const cursor=mount.querySelector('.fd-cursor');
  const autoLabel=mount.querySelector('.fd-auto-label');
  const announce=mount.querySelector('.fd-announcement');
  const colorsBar=mount.querySelector('.fd-color-filter');
  const refresh=mount.querySelector('.fd-refresh');
  const pin=mount.querySelector('.fd-pin');
  const close=mount.querySelector('.fd-close');
  const settingsButton=mount.querySelector('.fd-settings-button');
  const settingsPanel=mount.querySelector('.fd-settings-panel');
  const settingsToggle=mount.querySelector('.fd-settings-toggle');
  const quicklook=mount.querySelector('.fd-quicklook');
  const quicklookClose=mount.querySelector('.fd-quicklook-close');
  const quicklookTitle=mount.querySelector('.fd-quicklook-title');
  const quicklookImage=mount.querySelector('.fd-quicklook-image');
  const motion=window.matchMedia('(prefers-reduced-motion: reduce)');
  const workspaceItems=Object.fromEntries(['projects','inspiration','everyday'].map(key=>[key,data.filter(item=>item.group===key&&!item.parent).map(item=>item.id)]));
  let workspace='projects', selected=null, view='grid', staged=[], favorite=['proposal'], dragging=null;
  const tags=new Map([['plan',['yellow']],['refs',['green']],['colors',['orange']]]);
  let activeColor='all';
  let currentFolder=null, query='', dragSource=null, dragFrom=null, dragHoverTimer=null, dragOverTarget=null;
  // Preserve existing file nodes unless the visible file collection changes.
  // Replacing them on every update restarts their entrance animation and flashes
  // every thumbnail even when only the selection or staging badge changes.
  let renderedFileIDs=null;
  let playing=!motion.matches, visible=false, hovered=false, focused=false, timer=null, step=0, manualMessage='';
  let expanded=false, pinned=false, colorsVisible=true, hoverOverride=false, focusOverride=false;
  let hoverOpenTimer=null, hoverOpenedAt=-Infinity;
  let previewReturnFocus=null;
  const savedTabStops=new WeakMap();
  const focusableSelector='a[href], button, input, select, textarea, [tabindex]';
  function disableTabStop(element){
    if(!savedTabStops.has(element))savedTabStops.set(element,element.getAttribute('tabindex'));
    element.setAttribute('tabindex','-1');
  }
  function restoreTabStop(element){
    if(!savedTabStops.has(element))return;
    const original=savedTabStops.get(element);savedTabStops.delete(element);
    if(original===null)element.removeAttribute('tabindex');
    else element.setAttribute('tabindex',original);
  }
  function setExpanded(value){
    expanded=Boolean(value);
    if(!expanded){closePreview(false);setSettingsOpen(false);}
    root.classList.toggle('fd-collapsed',!expanded);
    panel.inert=!expanded;
    panel.setAttribute('aria-hidden',String(!expanded));
    // Preserve existing tab stops (including controls deliberately at -1),
    // while still supporting browsers that do not implement inert.
    panel.querySelectorAll(focusableSelector).forEach(element=>{
      if(expanded)restoreTabStop(element);else disableTabStop(element);
    });
    notch.setAttribute('aria-expanded',String(expanded));
    notch.setAttribute('aria-label',expanded?t.closePanel:t.openPanel);
  }
  function files(){
    let shown;
    if(currentFolder)shown=data.filter(item=>item.parent===currentFolder);
    else if(workspace==='staging')shown=data.filter(item=>staged.includes(item.id));
    else if(workspace==='favorites')shown=data.filter(item=>favorite.includes(item.id));
    else if(workspace==='recent')shown=data.filter(item=>['proposal','notes','idea','draft'].includes(item.id));
    else shown=data.filter(item=>workspaceItems[workspace].includes(item.id));
    if(query)shown=shown.filter(item=>name(item).toLocaleLowerCase().includes(query));
    if(activeColor==='none')shown=shown.filter(item=>!(tags.get(item.id)||[]).length);
    else if(activeColor!=='all')shown=shown.filter(item=>(tags.get(item.id)||[]).includes(activeColor));
    return shown;
  }
  function drawFiles(){
    const shown=files();
    // A native drag session is tied to its originating DOM node. Keep that
    // node mounted while showing another workspace, or the browser cancels it.
    if(dragging&&dragSource&&fileBox.contains(dragSource)){
      dragSource.classList.add('fd-drag-source');
      dragSource.setAttribute('aria-hidden','true');
      dragSource.setAttribute('tabindex','-1');
      Array.from(fileBox.children).forEach(child=>{if(child!==dragSource)child.remove();});
    }else fileBox.replaceChildren();
    if(!shown.length){const el=document.createElement('div');el.className='fd-empty';el.textContent=t.empty;fileBox.append(el);return;}
    shown.forEach(item=>{
      const button=document.createElement('button');button.type='button';button.className='fd-file';button.dataset.id=item.id;button.draggable=true;
      if(!expanded)disableTabStop(button);
      button.setAttribute('aria-pressed',String(selected===item.id));button.setAttribute('aria-label',`${name(item)} · ${t[item.type]}`);
      if(selected===item.id)button.classList.add('selected');
      const art=document.createElement('span');art.className=`fd-file-art fd-${item.type}`;art.setAttribute('aria-hidden','true');
      const itemTags=tags.get(item.id)||[];if(itemTags.length)art.dataset.color=itemTags[itemTags.length-1];
      if(item.type==='folder')art.innerHTML='<i></i>'; else if(item.type==='image')art.innerHTML='<i></i><b></b>'; else art.innerHTML='<i></i><i></i><i></i><i></i>';
      const label=document.createElement('span');label.className='fd-file-name';label.textContent=name(item);
      const type=document.createElement('span');type.className='fd-file-kind';type.textContent=t[item.type];
      button.append(art,label,type);fileBox.append(button);
    });
  }
  function setSettingsOpen(value){
    settingsPanel.hidden=!value;
    settingsButton.setAttribute('aria-expanded',String(value));
  }
  function syncUtilities(){
    pin.classList.toggle('active',pinned);pin.setAttribute('aria-pressed',String(pinned));
    pin.setAttribute('aria-label',pinned?t.unpin:t.pin);pin.setAttribute('title',pinned?t.unpin:t.pin);
    close.hidden=!pinned;colorsBar.hidden=!colorsVisible;settingsToggle.setAttribute('aria-pressed',String(colorsVisible));
  }
  function render(){
    syncUtilities();
    mount.querySelectorAll('[data-tab]').forEach(button=>{const active=button.dataset.tab===workspace;button.classList.toggle('active',active);button.setAttribute('aria-pressed',String(active));});
    mount.querySelectorAll('[data-view]').forEach(button=>{const active=button.dataset.view===view;button.classList.toggle('active',active);button.setAttribute('aria-pressed',String(active));});
    mount.querySelectorAll('[data-filter]').forEach(button=>{const active=button.dataset.filter===activeColor;button.classList.toggle('active',active);button.setAttribute('aria-pressed',String(active));});
    const folder=data.find(item=>item.id===currentFolder);
    location.textContent=folder?name(folder):labels[workspace];back.disabled=!currentFolder;hint.hidden=workspace!=='staging'; badge.textContent=String(staged.length);badge.hidden=staged.length===0;
    const shown=files();count.textContent=`${shown.length} ${t.items}`;add.disabled=!selected||workspace==='staging';favoriteAdd.disabled=!selected||workspace==='favorites';copySelect.disabled=!selected;
    fileBox.classList.toggle('fd-list',view==='list');
    const ids=shown.map(item=>item.id).join('\u001f');
    if(ids!==renderedFileIDs){
      renderedFileIDs=ids;
      drawFiles();
    } else {
      // A selection change does not alter the list and must not recreate it.
      fileBox.querySelectorAll('[data-id]').forEach(button=>{
        if(button===dragSource&&button.classList.contains('fd-drag-source'))return;
        const active=button.dataset.id===selected;
        button.classList.toggle('selected',active);
        button.setAttribute('aria-pressed',String(active));
        const art=button.children[0],itemTags=tags.get(button.dataset.id)||[];
        if(art){if(itemTags.length)art.dataset.color=itemTags[itemTags.length-1];else delete art.dataset.color;}
      });
    }
  }
  function say(message){manualMessage=message;announce.textContent=manualMessage;context.textContent=message;}
  function cancelHoverOpen(){
    if(hoverOpenTimer!==null)window.clearTimeout(hoverOpenTimer);
    hoverOpenTimer=null;
  }
  function stop(){cancelHoverOpen();playing=false;hoverOverride=false;focusOverride=false;root.classList.remove('fd-auto-running');syncAuto();schedule();}
  function syncAuto(){auto.setAttribute('aria-pressed',String(playing));autoLabel.textContent=playing?t.pause:t.play;auto.firstElementChild.textContent=playing?'Ⅱ':'▶';root.classList.toggle('fd-auto-running',playing);}
  function chooseWorkspace(value){if(!Object.hasOwn(labels,value))return;closePreview(false);workspace=value;currentFolder=null;query='';search.value='';selected=null;render();}
  function stageItem(id, byUser){if(!data.some(item=>item.id===id))return;if(!staged.includes(id))staged.push(id);if(byUser)say(t.staged);render();}
  function favoriteItem(id, byUser){if(!data.some(item=>item.id===id))return;if(!favorite.includes(id))favorite.push(id);if(byUser)say(t.addedFavorite);render();}
  function copyItem(id,destination){
    if(!data.some(item=>item.id===id))return;
    if(destination==='staging'){stageItem(id,true);return;}
    if(destination==='favorites'){favoriteItem(id,true);return;}
    if(!Object.hasOwn(workspaceItems,destination))return;
    if(!workspaceItems[destination].includes(id))workspaceItems[destination].push(id);
    say(`${t.copied} · ${labels[destination]}`);
    render();
  }
  function updateSelection(id){
    selected=id;
    fileBox.querySelectorAll('[data-id]').forEach(button=>{
      const active=button.dataset.id===id;
      button.classList.toggle('selected',active);
      button.setAttribute('aria-pressed',String(active));
    });
    add.disabled=workspace==='staging';favoriteAdd.disabled=workspace==='favorites';copySelect.disabled=false;
  }
  function openPreview(id,source){
    const item=data.find(value=>value.id===id);
    if(!expanded||!item||!['pdf','text','image'].includes(item.type)||!files().some(value=>value.id===id))return;
    stop();setSettingsOpen(false);
    previewReturnFocus=source||Array.from(fileBox.querySelectorAll('[data-id]')).find(button=>button.dataset.id===id&&!button.classList.contains('fd-drag-source'))||null;
    const asset=item.type==='pdf'?'sample-pdf.webp':item.type==='text'?'sample-text.webp':'desktop-landscape-ai.webp';
    quicklookImage.src=`${en?'../':''}assets/${asset}`;
    quicklookImage.alt=`${t.previewAlt} · ${name(item)}`;
    quicklookTitle.textContent=name(item);
    quicklook.hidden=false;
    quicklookClose.focus();
  }
  function closePreview(restoreFocus){
    if(quicklook.hidden)return;
    quicklook.hidden=true;
    if(restoreFocus&&expanded){
      const fallback=Array.from(fileBox.querySelectorAll('[data-id]')).find(button=>button.dataset.id===selected&&!button.classList.contains('fd-drag-source'));
      const destination=previewReturnFocus&&previewReturnFocus.isConnected!==false?previewReturnFocus:(fallback||notch);
      destination.focus();
    }
    previewReturnFocus=null;
  }
  // The cursor tip follows the actual element geometry, including responsive layouts.
  // Actions run only after the pointer arrives so the demonstration is legible.
  let cursorAnimation=null, cursorPoint=null;
  function cancelCursorAnimation(){
    if(!cursorAnimation)return;
    // Save the current visual position before cancelling, avoiding a jump on resume.
    if(cursor&&typeof window.getComputedStyle==='function')cursor.style.transform=window.getComputedStyle(cursor).transform;
    cursorAnimation.cancel();cursorAnimation=null;
  }
  function cursorTarget(value){
    if(value===0||value===6)return notch;
    if(value===1)return Array.from(fileBox.querySelectorAll('[data-id]')).find(item=>item.dataset.id==='proposal'&&!item.classList.contains('fd-drag-source'));
    if(value===2||value===3)return stageTarget;
    if(value===4)return Array.from(mount.querySelectorAll('[data-tab]')).find(item=>item.dataset.tab==='inspiration');
    if(value===5)return Array.from(mount.querySelectorAll('[data-view]')).find(item=>item.dataset.view==='list');
    return notch;
  }
  function moveCursor(value){
    const target=cursorTarget(value);
    if(!cursor||!target||typeof cursor.animate!=='function'){advance();return;}
    const bounds=root.getBoundingClientRect(),rect=target.getBoundingClientRect();
    if(!bounds.width||!bounds.height||!rect.width||!rect.height){advance();return;}
    // The native raster tip is at (2, 0) of 24 × 38 pixels; it renders at 18 × 28.5.
    const end={x:rect.left-bounds.left+rect.width/2-1.5,y:rect.top-bounds.top+rect.height/2};
    let start=cursorPoint||{x:bounds.width*.5-1.5,y:bounds.height*.05};
    const computed=typeof window.getComputedStyle==='function'?window.getComputedStyle(cursor).transform:'';
    const matrix=computed&&computed.match(/^matrix\(([^)]+)\)$/);
    const matrix3d=computed&&computed.match(/^matrix3d\(([^)]+)\)$/);
    if(matrix){const values=matrix[1].split(',').map(Number);if(values.length===6)start={x:values[4],y:values[5]};}
    else if(matrix3d){const values=matrix3d[1].split(',').map(Number);if(values.length===16)start={x:values[12],y:values[13]};}
    const dx=end.x-start.x,dy=end.y-start.y,distance=Math.hypot(dx,dy);
    // A shallow perpendicular arc, with the bend limited on long movements.
    const curve=Math.min(45,distance*.16)*(value%2===0?1:-1);
    const normal=distance?{x:-dy/distance,y:dx/distance}:{x:0,y:0};
    const control={x:(start.x+end.x)/2+normal.x*curve,y:(start.y+end.y)/2+normal.y*curve};
    const frames=Array.from({length:17},(_,i)=>{const p=i/16,q=1-p;return {transform:`translate3d(${(q*q*start.x+2*q*p*control.x+p*p*end.x).toFixed(2)}px, ${(q*q*start.y+2*q*p*control.y+p*p*end.y).toFixed(2)}px, 0)`};});
    cursorAnimation=cursor.animate(frames,{duration:Math.max(480,Math.min(850,520+distance*.55)),easing:'cubic-bezier(.33,0,.2,1)',fill:'forwards'});
    cursorAnimation.onfinish=()=>{cursor.style.transform=frames[frames.length-1].transform;cursorPoint=end;cursorAnimation.cancel();cursorAnimation=null;advance();};
  }
  function schedule(){if(timer!==null)window.clearTimeout(timer);timer=null;cancelCursorAnimation();if(!playing||!visible||document.hidden||(hovered&&!hoverOverride)||(focused&&!focusOverride))return;
    if(cursor&&!cursorPoint){const bounds=root.getBoundingClientRect(),rect=notch.getBoundingClientRect();if(bounds.width&&rect.width){cursorPoint={x:rect.left-bounds.left+rect.width/2-1.5,y:rect.top-bounds.top+rect.height/2};cursor.style.transform=`translate3d(${cursorPoint.x}px, ${cursorPoint.y}px, 0)`;}}
    timer=window.setTimeout(()=>{timer=null;moveCursor(step);},step===0?350:650);}
  function advance(){timer=null;if(!playing||!visible||document.hidden||(hovered&&!hoverOverride)||(focused&&!focusOverride))return;
    root.dataset.demoStep=String(step);
    if(step===0){workspace='projects';currentFolder=null;query='';search.value='';selected=null;view='grid';setExpanded(true);}
    else if(step===1){selected='proposal';}
    else if(step===2&&!staged.includes('proposal')){staged.push('proposal');}
    else if(step===3){workspace='staging';currentFolder=null;selected=null;}
    else if(step===4){workspace='inspiration';currentFolder=null;selected='idea';view='grid';}
    else if(step===5){view='list';}
    else if(step===6&&!pinned){setExpanded(false);}
    render();step=(step+1)%7;schedule();
  }
  mount.addEventListener('click',event=>{
    const control=event.target.closest('button');if(!control||!mount.contains(control))return;
    if(control!==settingsButton&&control!==settingsToggle&&!settingsPanel.hidden)setSettingsOpen(false);
    if(control===auto){playing=!playing;if(playing){hoverOverride=hovered;focusOverride=focused;}else{hoverOverride=false;focusOverride=false;}syncAuto();schedule();return;}
    if(control===quicklookClose){closePreview(true);return;}
    if(control===refresh){stop();query='';search.value='';activeColor='all';selected=null;render();return;}
    if(control===pin){stop();pinned=!pinned;syncUtilities();return;}
    if(control===close){stop();pinned=false;syncUtilities();setExpanded(false);notch.focus();return;}
    if(control===settingsButton){stop();setSettingsOpen(settingsPanel.hidden);return;}
    if(control===settingsToggle){stop();colorsVisible=!colorsVisible;if(!colorsVisible)activeColor='all';selected=null;render();return;}
    if(control===notch){
      cancelHoverOpen();
      // A pointer click immediately after dwell-open is the same intent, not a close.
      if(event.detail>0&&Date.now()-hoverOpenedAt<300){hoverOpenedAt=-Infinity;return;}
      hoverOpenedAt=-Infinity;
      stop();setExpanded(!expanded);return;
    }
    if(control.dataset.tab){stop();chooseWorkspace(control.dataset.tab);return;}
    if(control.dataset.filter){stop();activeColor=control.dataset.filter;selected=null;render();return;}
    if(control.dataset.view){stop();view=control.dataset.view;render();return;}
    if(control===back){stop();currentFolder=null;selected=null;render();return;}
    if(control.dataset.id){stop();updateSelection(control.dataset.id);return;}
    if(control===add&&!add.disabled){stop();stageItem(selected,true);}
    if(control===favoriteAdd&&!favoriteAdd.disabled){stop();favoriteItem(selected,true);}
  });
  search.addEventListener('input',()=>{stop();query=search.value.trim().toLocaleLowerCase();selected=null;render();});
  copySelect.addEventListener('change',()=>{
    const destination=copySelect.value;copySelect.value='';
    if(!selected||!Object.hasOwn(workspaceItems,destination))return;
    stop();copyItem(selected,destination);
  });
  fileBox.addEventListener('dblclick',event=>{
    const file=event.target.closest('[data-id]');
    const item=file&&data.find(value=>value.id===file.dataset.id);
    if(!item)return;
    if(item.type!=='folder'){openPreview(item.id,file);return;}
    stop();currentFolder=item.id;selected=null;query='';search.value='';render();
  });
  function clearDragHover(){
    if(dragHoverTimer!==null)window.clearTimeout(dragHoverTimer);
    dragHoverTimer=null;
    if(dragOverTarget)dragOverTarget.classList.remove('fd-drop-over');
    dragOverTarget=null;
  }
  fileBox.addEventListener('dragstart',event=>{
    const file=event.target.closest('[data-id]');if(!file||!event.dataTransfer)return;
    stop();dragging=file.dataset.id;dragSource=file;dragFrom=workspace;root.classList.add('fd-dragging');updateSelection(dragging);context.textContent=t.drag;
    event.dataTransfer.effectAllowed='copy';event.dataTransfer.setData('application/x-filedock-demo',dragging);
    mount.querySelectorAll('[data-tab], [data-filter]').forEach(target=>{
      if(target.dataset.tab==='recent'||target.dataset.filter==='all'||target.dataset.filter==='none')return;
      target.classList.add('fd-drop-ready');
    });
  });
  fileBox.addEventListener('dragend',()=>{
    const sourceWasParked=dragSource&&dragSource.classList.contains('fd-drag-source');
    clearDragHover();fileBox.classList.remove('fd-drop-over');
    mount.querySelectorAll('[data-tab], [data-filter]').forEach(tab=>tab.classList.remove('fd-drop-ready','fd-drop-over'));
    dragging=null;dragSource=null;dragFrom=null;root.classList.remove('fd-dragging');context.textContent=manualMessage||t.status;
    if(sourceWasParked)renderedFileIDs=null;
    render();
  });
  mount.querySelectorAll('[data-tab]').forEach(tab=>{
    if(tab.dataset.tab==='recent')return;
    tab.addEventListener('dragenter',event=>{
      if(!dragging)return;event.preventDefault();event.stopPropagation();
      if(dragOverTarget===tab)return;
      clearDragHover();dragOverTarget=tab;tab.classList.add('fd-drop-over');context.textContent=`${t.release} · ${labels[tab.dataset.tab]}`;
      if(tab.dataset.tab!==workspace)dragHoverTimer=window.setTimeout(()=>{
        dragHoverTimer=null;
        if(dragging&&dragOverTarget===tab)chooseWorkspace(tab.dataset.tab);
      },450);
    });
    tab.addEventListener('dragover',event=>{if(!dragging)return;event.preventDefault();event.stopPropagation();event.dataTransfer.dropEffect='copy';});
    tab.addEventListener('dragleave',event=>{
      if(event.relatedTarget&&tab.contains(event.relatedTarget))return;
      if(dragOverTarget===tab){clearDragHover();context.textContent=t.drag;}
    });
    tab.addEventListener('drop',event=>{
      if(!dragging)return;event.preventDefault();event.stopPropagation();
      clearDragHover();const destination=tab.dataset.tab;
      chooseWorkspace(destination);copyItem(dragging,destination);
    });
  });
  mount.querySelectorAll('[data-filter]').forEach(button=>{
    if(!colorNames.includes(button.dataset.filter))return;
    button.addEventListener('dragenter',event=>{
      if(!dragging)return;event.preventDefault();event.stopPropagation();
      clearDragHover();dragOverTarget=button;button.classList.add('fd-drop-over');
      context.textContent=`${t.tagged} · ${t[button.dataset.filter]}`;
    });
    button.addEventListener('dragover',event=>{if(!dragging)return;event.preventDefault();event.stopPropagation();event.dataTransfer.dropEffect='copy';});
    button.addEventListener('dragleave',event=>{
      if(event.relatedTarget&&button.contains(event.relatedTarget))return;
      if(dragOverTarget===button){clearDragHover();context.textContent=t.drag;}
    });
    button.addEventListener('drop',event=>{
      if(!dragging)return;event.preventDefault();event.stopPropagation();
      const itemTags=tags.get(dragging)||[];
      if(!itemTags.includes(button.dataset.filter))tags.set(dragging,[...itemTags,button.dataset.filter]);
      clearDragHover();say(`${t.tagged} · ${t[button.dataset.filter]}`);render();
    });
  });
  fileBox.addEventListener('dragover',event=>{
    if(!dragging)return;event.preventDefault();event.stopPropagation();
    event.dataTransfer.dropEffect='copy';fileBox.classList.add('fd-drop-over');context.textContent=`${t.release} · ${labels[workspace]}`;
  });
  fileBox.addEventListener('dragleave',event=>{
    if(event.relatedTarget&&fileBox.contains(event.relatedTarget))return;
    fileBox.classList.remove('fd-drop-over');
  });
  fileBox.addEventListener('drop',event=>{
    if(!dragging)return;event.preventDefault();event.stopPropagation();fileBox.classList.remove('fd-drop-over');
    if(workspace!==dragFrom||workspace==='favorites'||workspace==='staging')copyItem(dragging,workspace);
  });
  // Never let a real external file navigate the page or enter demo state.
  root.addEventListener('dragover',event=>{if(!dragging){event.preventDefault();if(event.dataTransfer)event.dataTransfer.dropEffect='none';}});
  root.addEventListener('drop',event=>{if(!dragging)event.preventDefault();});
  notch.addEventListener('pointerenter',event=>{
    if(expanded||(event.pointerType!=='mouse'&&event.pointerType!=='pen'))return;
    cancelHoverOpen();
    hoverOpenTimer=window.setTimeout(()=>{
      hoverOpenTimer=null;
      if(expanded)return;
      stop();setExpanded(true);hoverOpenedAt=Date.now();
    },450);
  });
  notch.addEventListener('pointerleave',cancelHoverOpen);
  notch.addEventListener('pointercancel',cancelHoverOpen);
  notch.addEventListener('pointerdown',cancelHoverOpen);
  root.addEventListener('pointerenter',event=>{if(event.pointerType!=='touch'){hovered=true;hoverOverride=false;schedule();}});
  root.addEventListener('pointerleave',event=>{if(event.pointerType!=='touch'){hovered=false;hoverOverride=false;schedule();}});
  root.addEventListener('focusin',()=>{focused=true;focusOverride=false;schedule();});
  root.addEventListener('focusout',event=>{if(!event.relatedTarget||!root.contains(event.relatedTarget)){focused=false;focusOverride=false;schedule();}});
  root.addEventListener('keydown',event=>{
    if(event.key==='Tab'&&!quicklook.hidden){event.preventDefault();quicklookClose.focus();return;}
    if(event.key==='Escape'&&!settingsPanel.hidden){event.preventDefault();event.stopPropagation();setSettingsOpen(false);settingsButton.focus();return;}
    if(event.key==='Escape'&&!quicklook.hidden){
      event.preventDefault();event.stopPropagation();closePreview(true);return;
    }
    if((event.key===' '||event.code==='Space')&&expanded&&quicklook.hidden&&selected){
      const target=event.target;
      const selectedFile=target&&target.closest('[data-id]');
      if(target===root||target===panel||(selectedFile&&fileBox.contains(selectedFile))){
        const item=data.find(value=>value.id===selected);
        if(item&&['pdf','text','image'].includes(item.type)){
          event.preventDefault();openPreview(selected,selectedFile||null);return;
        }
      }
    }
    if(event.key==='Escape'&&expanded){
      event.preventDefault();
      stop();
      setExpanded(false);
      notch.focus();
    }
  });
  document.addEventListener('visibilitychange',schedule);
  window.addEventListener('resize',schedule,{passive:true});
  if('IntersectionObserver' in window){const observer=new IntersectionObserver(entries=>{visible=entries.some(entry=>entry.target===root&&entry.isIntersecting);schedule();},{threshold:.1});observer.observe(root);}
  else {const check=()=>{const r=root.getBoundingClientRect();visible=r.bottom>0&&r.top<window.innerHeight;schedule();};window.addEventListener('scroll',check,{passive:true});window.addEventListener('resize',check,{passive:true});check();}
  if(typeof motion.addEventListener==='function')motion.addEventListener('change',event=>{if(event.matches)stop();});
  // Other demo components may add controls while the panel is collapsed.
  // Keep them out of the tab order on browsers without native inert support.
  if(typeof MutationObserver==='function'){
    const focusObserver=new MutationObserver(records=>{
      if(expanded)return;
      records.forEach(record=>record.addedNodes.forEach(node=>{
        if(node.nodeType!==1)return;
        if(node.matches(focusableSelector))disableTabStop(node);
        node.querySelectorAll(focusableSelector).forEach(disableTabStop);
      }));
    });
    focusObserver.observe(panel,{childList:true,subtree:true});
  }
  setExpanded(false);render();syncAuto();root.dataset.demoStep='6';tour.classList.add('mock-ready');
})();
