(() => {
  'use strict';
  const workspaceHost = document.querySelector('.feature-workspaces .feature-art');
  const colorHost = document.querySelector('.feature-color .feature-art');
  if (!workspaceHost && !colorHost) return;
  const en = document.documentElement.lang.toLowerCase().startsWith('en');
  const t = en ? {
    workspaceLabel:'Interactive workspaces with sample files', colorLabel:'Interactive color tag filters with sample files',
    projects:'Projects', inspiration:'Inspiration', everyday:'Everyday', favorites:'Favorites', staging:'Staging',
    all:'All', red:'Red', orange:'Orange', yellow:'Yellow', green:'Green', blue:'Blue', purple:'Purple', gray:'Gray',
    tags:'Filter by color', assign:'Tag selected', choose:'Select a file, then choose a color', cancel:'Cancel tagging',
    tagged:'Tag added', sample:'Sample files', hint:'Select a file and choose a tag, or drag it to a color', empty:'No sample files with this tag', items:'items'
  } : {
    workspaceLabel:'工作区交互演示，使用示例文件', colorLabel:'颜色标签交互演示，使用示例文件',
    projects:'项目资料', inspiration:'灵感收集', everyday:'日常', favorites:'收藏', staging:'暂存区',
    all:'全部', red:'红色', orange:'橙色', yellow:'黄色', green:'绿色', blue:'蓝色', purple:'紫色', gray:'灰色',
    tags:'按颜色筛选', assign:'给选中文件加标签', choose:'选择文件，再选择颜色', cancel:'取消添加标签',
    tagged:'已添加标签', sample:'示例文件', hint:'选择文件后添加标签，或拖到颜色上', empty:'没有此颜色的示例文件', items:'个项目'
  };
  const files = [
    { id:'assets',group:'projects',type:'folder',zh:'设计素材',en:'Design assets',tags:['blue'] },
    { id:'refs',group:'projects',type:'folder',zh:'参考资料',en:'References',tags:['green'] },
    { id:'plan',group:'projects',type:'folder',zh:'本周计划',en:'This week',tags:['yellow'] },
    { id:'proposal',group:'projects',type:'pdf',zh:'产品方案.pdf',en:'Product brief.pdf',tags:['red'] },
    { id:'notes',group:'projects',type:'text',zh:'项目笔记.md',en:'Project notes.md',tags:['gray'] },
    { id:'idea',group:'inspiration',type:'image',zh:'海边的光.png',en:'Coastal light.png',tags:['blue'] },
    { id:'colors',group:'inspiration',type:'folder',zh:'配色参考',en:'Color studies',tags:['orange'] },
    { id:'draft',group:'inspiration',type:'pdf',zh:'视觉草稿.pdf',en:'Visual draft.pdf',tags:['purple'] },
    { id:'reading',group:'inspiration',type:'text',zh:'灵感摘录.md',en:'Ideas.md',tags:[] },
    { id:'journal',group:'everyday',type:'folder',zh:'生活记录',en:'Journal',tags:['green'] },
    { id:'todo',group:'everyday',type:'text',zh:'待办清单.txt',en:'To-do.txt',tags:['yellow'] },
    { id:'archive',group:'everyday',type:'folder',zh:'归档',en:'Archive',tags:['gray'] }
  ];
  const byId = new Map(files.map(item => [item.id, item]));
  const name = item => en ? item.en : item.zh;
  const icons = {
    projects:'<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="4" y="4" width="16" height="16" rx="4" stroke-dasharray="3 2"/></svg>',
    inspiration:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3v11m-4-4 4 4 4-4M5 12l-2 3v4h18v-4l-2-3"/></svg>',
    everyday:'<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="3" y="4" width="18" height="13" rx="2"/><path d="M12 17v3m-4 0h8"/></svg>',
    favorites:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="m12 3 2.7 5.6 6.1.9-4.4 4.3 1 6.1-5.4-2.9-5.4 2.9 1-6.1-4.4-4.3 6.1-.9z"/></svg>',
    staging:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="m3.5 12 3.6-6.6h9.8l3.6 6.6v6.2c0 .8-.6 1.4-1.4 1.4H4.9c-.8 0-1.4-.6-1.4-1.4zM3.7 12h5l1.2 2.5h4.2l1.2-2.5h5"/></svg>'
  };
  const allColors = ['red','orange','yellow','green','blue','purple','gray'];
  const fileMarkup = item => `<button type="button" class="fws-file" data-file="${item.id}" aria-pressed="false" draggable="false"><span class="fws-art fd-file-art fd-${item.type}" ${item.type==='folder' && item.tags[0] ? `data-color="${item.tags[0]}"` : ''} aria-hidden="true"></span><span class="fws-file-name">${name(item)}</span></button>`;
  const activateHost = (host, label) => {
    host.removeAttribute('aria-hidden');
    // Decorative placeholder rules target descendant spans and dots; remove
    // those classes once real controls replace the no-JavaScript fallback.
    host.classList.remove('art-tabs','art-colors');
    host.classList.add('fws-interactive');
    host.setAttribute('role','region');
    host.setAttribute('aria-label',label);
  };
  if (workspaceHost) {
    activateHost(workspaceHost,t.workspaceLabel);
    const keys=['projects','inspiration','everyday','favorites','staging'];
    workspaceHost.innerHTML = `<div class="fws-window fws-workspaces"><div class="fws-titlebar"><div class="fws-tabs" role="group" aria-label="${t.workspaceLabel}">${keys.map(key=>`<button type="button" class="fws-tab" data-workspace="${key}" aria-label="${t[key]}" title="${t[key]}" aria-pressed="${key==='projects'}">${icons[key]}<span>${t[key]}</span></button>`).join('')}</div></div><div class="fws-path"><span aria-hidden="true">‹ &nbsp; ›</span><strong>${t.projects}</strong><span class="fws-path-hint">${t.sample}</span></div><div class="fws-files" aria-live="polite"></div><div class="fws-footer"><span>${t.sample}</span><span class="fws-count"></span></div></div>`;
    const buttons = Array.from(workspaceHost.querySelectorAll('[data-workspace]'));
    const list = workspaceHost.querySelector('.fws-files');
    const path = workspaceHost.querySelector('.fws-path strong');
    const count = workspaceHost.querySelector('.fws-count');
    const show = key => {
      const shown = key==='favorites' ? files.filter(item => ['proposal','idea','refs'].includes(item.id)) : key==='staging' ? files.filter(item => ['notes','draft'].includes(item.id)) : files.filter(item => item.group===key);
      buttons.forEach(button=>button.setAttribute('aria-pressed',String(button.dataset.workspace===key)));
      list.innerHTML=shown.map(item=>fileMarkup(item)).join('');
      path.textContent=t[key]; count.textContent=`${shown.length} ${t.items}`;
    };
    workspaceHost.addEventListener('click',event=>{
      const tab=event.target.closest('[data-workspace]');
      if(tab && workspaceHost.contains(tab)){ show(tab.dataset.workspace); return; }
      const file=event.target.closest('[data-file]');
      if(file && workspaceHost.contains(file)){
        list.querySelectorAll('[data-file]').forEach(button=>button.setAttribute('aria-pressed',String(button===file)));
      }
    });
    show('projects');
  }
  if (colorHost) {
    activateHost(colorHost,t.colorLabel);
    const sampleIds=['assets','refs','plan','proposal','notes','colors','draft'];
    const samples=sampleIds.map(id=>byId.get(id));
    const colors=['all',...allColors];
    colorHost.innerHTML=`<div class="fws-window fws-colors"><div class="fws-path"><strong>${t.tags}</strong><span class="fws-path-hint">${t.sample}</span></div><div class="fws-files" aria-live="polite"></div><div class="fws-color-footer"><div class="fws-color-controls" role="group" aria-label="${t.tags}">${colors.map(key=>`<button type="button" class="fws-color" data-color-filter="${key}" aria-label="${t[key]}" title="${t[key]}" aria-pressed="${key==='all'}">${key==='all'?`<span>${t.all}</span>`:`<i data-color="${key}" aria-hidden="true"></i>`}</button>`).join('')}</div><button type="button" class="fws-assign" aria-pressed="false">${t.assign}</button></div><div class="fws-status" role="status" aria-live="polite">${t.hint}</div></div>`;
    const list=colorHost.querySelector('.fws-files');
    const status=colorHost.querySelector('.fws-status');
    const assign=colorHost.querySelector('.fws-assign');
    const controls=Array.from(colorHost.querySelectorAll('[data-color-filter]'));
    let filter='all', selected=null, tagging=false, pointerDrag=null, suppressFileClick=false;
    const render = () => {
      const shown=filter==='all'?samples:samples.filter(item=>item.tags.includes(filter));
      list.innerHTML=shown.length?shown.map(item=>fileMarkup(item)).join(''):`<p class="fws-empty">${t.empty}</p>`;
      list.querySelectorAll('[data-file]').forEach(button=>button.setAttribute('aria-pressed',String(button.dataset.file===selected)));
      controls.forEach(button=>button.setAttribute('aria-pressed',String(button.dataset.colorFilter===filter)));
      assign.setAttribute('aria-pressed',String(tagging));
      assign.textContent=tagging?t.cancel:t.assign;
    };
    const addTag = (id,color) => {
      const item=byId.get(id);
      if(!item || !samples.includes(item) || !allColors.includes(color)) return;
      if(!item.tags.includes(color))item.tags.push(color);
      selected=id; filter=color; tagging=false; status.textContent=`${t.tagged} · ${name(item)} · ${t[color]}`; render();
    };
    colorHost.addEventListener('click',event=>{
      const file=event.target.closest('[data-file]');
      if(file && colorHost.contains(file)){
        if(suppressFileClick){suppressFileClick=false;return;}
        selected=file.dataset.file; list.querySelectorAll('[data-file]').forEach(button=>button.setAttribute('aria-pressed',String(button===file))); return;
      }
      if(event.target.closest('.fws-assign')){tagging=!tagging;status.textContent=tagging?t.choose:t.hint;render();return;}
      const button=event.target.closest('[data-color-filter]');
      if(!button || !colorHost.contains(button))return;
      const color=button.dataset.colorFilter;
      if(tagging && color!=='all'){
        if(!selected){status.textContent=t.choose;return;}
        addTag(selected,color);
      }else{filter=color;selected=null;tagging=false;status.textContent=t.hint;render();}
    });
    // Use a captured pointer for sample-only drag/drop, keeping touch scroll free.
    const clearPointer = () => {
      const state=pointerDrag;
      pointerDrag=null;
      if(!state)return;
      if(state.hover)state.hover.classList.remove('is-drop-target');
      if(state.ghost)state.ghost.remove();
      if(state.source){
        state.source.classList.remove('is-dragging');
        if(typeof state.source.hasPointerCapture==='function' && state.source.hasPointerCapture(state.pointerId)){
          try { state.source.releasePointerCapture(state.pointerId); } catch (_) { /* Already released. */ }
        }
      }
    };
    const colorAt = (x,y) => {
      const hit=document.elementFromPoint(x,y);
      const button=hit && hit.closest('[data-color-filter]');
      return button && colorHost.contains(button) && button.dataset.colorFilter!=='all' ? button : null;
    };
    colorHost.addEventListener('pointerdown',event=>{
      const button=event.target.closest('[data-file]');
      if(!button || !colorHost.contains(button) || event.button!==0 || event.pointerType==='touch')return;
      pointerDrag={id:button.dataset.file,pointerId:event.pointerId,x:event.clientX,y:event.clientY,active:false,hover:null,source:button,ghost:null};
      if(typeof button.setPointerCapture==='function'){
        try { button.setPointerCapture(event.pointerId); } catch (_) { /* Drop remains available through the tag button. */ }
      }
    });
    colorHost.addEventListener('pointermove',event=>{
      if(!pointerDrag || pointerDrag.pointerId!==event.pointerId)return;
      if(!pointerDrag.active && Math.hypot(event.clientX-pointerDrag.x,event.clientY-pointerDrag.y)<6)return;
      if(!pointerDrag.active){
        pointerDrag.active=true;
        pointerDrag.source.classList.add('is-dragging');
        const ghost=document.createElement('div');
        ghost.className='fws-drag-preview';
        ghost.setAttribute('aria-hidden','true');
        ghost.textContent=name(byId.get(pointerDrag.id));
        document.body.appendChild(ghost);
        pointerDrag.ghost=ghost;
      }
      if(event.cancelable)event.preventDefault();
      pointerDrag.ghost.style.transform=`translate3d(${event.clientX+12}px, ${event.clientY+12}px, 0)`;
      const next=colorAt(event.clientX,event.clientY);
      if(pointerDrag.hover && pointerDrag.hover!==next)pointerDrag.hover.classList.remove('is-drop-target');
      pointerDrag.hover=next;
      if(next)next.classList.add('is-drop-target');
    });
    colorHost.addEventListener('pointerup',event=>{
      if(!pointerDrag || pointerDrag.pointerId!==event.pointerId)return;
      const state=pointerDrag, target=state.active?colorAt(event.clientX,event.clientY):null;
      clearPointer();
      if(target){
        // Do not let the compatibility click reselect the stale drag source.
        suppressFileClick=true;
        addTag(state.id,target.dataset.colorFilter);
        window.setTimeout(()=>{suppressFileClick=false;},0);
      }
    });
    colorHost.addEventListener('pointercancel',clearPointer);
    colorHost.addEventListener('lostpointercapture',clearPointer);
    window.addEventListener('blur',clearPointer);
    window.addEventListener('scroll',clearPointer,{passive:true});
    document.addEventListener('visibilitychange',()=>{if(document.hidden)clearPointer();});
    render();
  }
})();
