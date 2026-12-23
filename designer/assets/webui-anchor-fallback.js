window.WebUIAnchorFallback=(function(){
'use strict';
var on=0,raf=0,ls=[];
var opp={top:'bottom',bottom:'top',left:'right',right:'left'};
function dc(el){
var p=(el.getAttribute('data-anchor')||'').split(' '),o=+p[2],c=+p[4];
return {s:p[0]||'bottom',a:p[1]||'start',o:isNaN(o)||p[2]===''?4:o,f:p[3]!=='none',p:isNaN(c)||p[4]===''?8:c};
}
function po(el){try{return el.matches(':popover-open');}catch(e){return false;}}
function lv(el){return po(el)||el.hasAttribute('data-open');}
function an(el,g){
return g||el.__anchor||document.getElementById(el.getAttribute('data-anchor-to')||'')||(el.id?document.querySelector('[popovertarget="'+el.id+'"]'):null);
}
function rv(el,r){
var d=dc(el),w=el.offsetWidth||1,h=el.offsetHeight||1,vw=innerWidth,vh=innerHeight,s=d.s,o=d.o,p=d.p;
if(s==='leading'||s==='trailing'){s=(s==='leading')!==(getComputedStyle(el).direction==='rtl')?'left':'right';}
function pos(x){return x==='bottom'?r.bottom+o:x==='top'?r.top-o-h:x==='right'?r.right+o:r.left-o-w;}
function ok(x){var q=pos(x);return x==='bottom'||x==='right'?q+(x==='bottom'?h:w)<=(x==='bottom'?vh:vw)-p:q>=p;}
if(!ok(s)&&d.f&&ok(opp[s])){s=opp[s];}
var q=pos(s),e=d.a==='start'?0:d.a==='end'?1:2,x=q,y=q;
if(s==='bottom'||s==='top'){x=[r.left,r.right-w,(r.left+r.right-w)/2][e];}
else{y=[r.top,r.bottom-h,(r.top+r.bottom-h)/2][e];}
return {left:Math.min(Math.max(x,p),Math.max(p,vw-p-w)),top:Math.min(Math.max(y,p),Math.max(p,vh-p-h))};
}
function pp(el){
var a=an(el,null),q=a&&rv(el,a.getBoundingClientRect());
if(!q){return;}
el.style.position='fixed';el.style.inset='auto';el.style.margin='0';
el.style.left=q.left+'px';el.style.top=q.top+'px';
el.setAttribute('data-webui-anchor-mode','js');
}
function oo(el,a){
if(!el){return;}
if(a){el.__anchor=a;}
if(el.__css==null){el.__css=el.style.cssText;}
var p=el.showPopover&&el.hidePopover;
if(!el.hasAttribute('popover')){
el.setAttribute('data-open','');el.style.display='block';el.__own=1;
if(p){el.setAttribute('popover','manual');}
}
if(p){
if(!po(el)){try{el.showPopover();}catch(e){}}
el.setAttribute('data-webui-layer','popover');
}else{
el.style.zIndex='2147483000';el.setAttribute('data-webui-layer','positioned');
}
pp(el);
if(ls.indexOf(el)<0){ls.push(el);}
}
function cc(el){
if(!el){return;}
if(po(el)){try{el.hidePopover();}catch(e){}}
if(el.__css!=null){el.style.cssText=el.__css;el.__css=null;}
el.removeAttribute('data-webui-anchor-mode');el.removeAttribute('data-webui-layer');
if(el.__own){el.removeAttribute('data-open');el.removeAttribute('popover');el.__own=0;}
el.__anchor=null;
var i=ls.indexOf(el);if(i>=0){ls.splice(i,1);}
}
function rr(){
if(raf){return;}
var run=function(){raf=0;for(var i=0;i<ls.length;i++){if(ls[i].isConnected&&lv(ls[i])){pp(ls[i]);}}};
raf=requestAnimationFrame(run);
}
function ek(e){
if(e.key!=='Escape'){return;}
for(var i=ls.length;i--;){if(ls[i].getAttribute('data-webui-layer')!=='popover'){cc(ls[i]);break;}}
}
function tg(e){e&&e.newState==='open'?oo(this):cc(this);}
function aa(root){
if(!on){
on=1;
['scroll','resize'].forEach(function(n){addEventListener(n,rr,true);});
['click','keydown'].forEach(function(n){addEventListener(n,ek,true);});
}
var l=(root&&root.querySelectorAll?root:document).querySelectorAll('[data-anchor]'),i,el;
for(i=0;i<l.length;i++){
el=l[i];
if(!el.__bound){el.__bound=1;el.addEventListener('toggle',tg);}
if(lv(el)){oo(el,null);}
}
}
return {attach:aa,place:pp,open:oo,close:cc,refresh:rr};
})();
