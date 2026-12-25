const {lancerNavigateur,urlFichier}=require('./env');
const assert=require('node:assert/strict'),fs=require('node:fs');
(async()=>{
 const browser=await lancerNavigateur();
 try{
  const c=await browser.newContext({viewport:{width:390,height:844},timezoneId:'Europe/Paris'});
  const p=await c.newPage();const errors=[];p.on('pageerror',e=>errors.push(e.message));
  await p.addInitScript(()=>{window.supabase={createClient:()=>({auth:{
    getSession:async()=>({data:{session:window.qaUser?{user:{id:window.qaUser}}:null}}),
    onAuthStateChange:()=>({data:{subscription:{unsubscribe(){}}}})},rpc:async()=>({data:[]})})};});
  await p.goto(urlFichier('dashboard.html'));
  await p.evaluate(()=>{
    document.getElementById('login-screen').style.display='none';
    document.getElementById('app').classList.add('visible');
    window.HCSync=null;window.HCParcours=null;verifierAccesPartenaireEnCours=()=>{};
    window.qaUser='A';window.qaOpened=null;window.qaDelay=0;window.qaError=false;window.qaWrites=0;
    const now=new Date().toISOString();
    window.qaRows=[
      {id:'n1',destinataire:'A',espace:'convoyeur',evenement:'mission_attribuee',mission_id:'m1',cree_le:now,lu_le:null},
      {id:'n2',destinataire:'A',espace:'convoyeur',evenement:'mission_terminee',mission_id:'m2',cree_le:now,lu_le:null},
      {id:'n3',destinataire:'A',espace:'client',evenement:'mission_planifiee',mission_id:'c1',cree_le:now,lu_le:null},
      {id:'n4',destinataire:'X',espace:'admin',evenement:'candidature_recue',mission_id:'a1',cree_le:now,lu_le:null},
      {id:'n5',destinataire:'B',espace:'convoyeur',evenement:'mission_attribuee',mission_id:'b1',cree_le:now,lu_le:null}
    ];
    currentRole='convoyeur';window._currentConvoyeur={id:'p1'};
    sbAuth.from=(table)=>{
      const user=window.qaUser;let filters=[],head=false,patch=null,range=null,single=false;
      const q={
        select(cols,opt){head=!!opt?.head;return this;},
        eq(k,v){filters.push(x=>x[k]===v);return this;},
        is(k,v){filters.push(x=>x[k]===v);return this;},
        order(){return this;},
        range(a,b){range=[a,b];return this;},
        maybeSingle(){single=true;return this;},
        update(champs){patch=champs;return this;},
        then(resolve){
          const delay=window.qaDelay;
          return new Promise(r=>setTimeout(r,delay)).then(()=>{
            if(window.qaError)return {error:{message:'unavailable'}};
            if(table==='notifications_espaces'){
              let a=window.qaRows.filter(x=>x.destinataire===user&&filters.every(f=>f(x)));
              if(patch){window.qaWrites++;a.forEach(x=>Object.assign(x,patch));return {data:null,error:null};}
              if(head)return {count:a.length,error:null};
              if(range)a=a.slice(range[0],range[1]+1);return {data:a.map(x=>({...x})),error:null};
            }
            if(table==='v_mes_missions')return {data:user==='A'?{id:'c1'}:null,error:null};
            if(table==='missions')return {data:user==='X'?{id:'a1'}:null,error:null};
            return {data:single?null:[],error:null};
          }).then(resolve);
        }
      };return q;
    };
    window.qaMissions=[{id:'m1',convoyeur_id:'p1',statut:'acceptee',date_prise_en_charge:'2099-12-25T10:00:00',date_livraison:'2099-12-25T15:00:00'}];
    lireMissionsPartenaire=async()=>qaMissions;
    const originalShow=showPage;
    showPage=(id)=>{
      window.qaPage=id;document.querySelectorAll('.page').forEach(e=>e.classList.toggle('active',e.id==='page-'+id));
      window.dispatchEvent(new Event('hc:page'));
    };
    chargerMissionsAttribuees=async()=>{document.getElementById('conv-missions-table').innerHTML='<article data-mission-partenaire="m1">Mission test</article>';window.qaOpened='m1'};
    ouvrirRecapMissionClient=async(id)=>{window.qaOpened=id};
    window.HCMissions={openMission:async(id)=>{window.qaOpened=id}};
    window.qaRole=async(r,u)=>{currentRole=r;window.qaUser=u;window.qaOpened=null;showPage(r+'-dashboard');document.getElementById('topbar-title').textContent='Tableau de bord';document.getElementById('topbar-sub').textContent=r==='convoyeur'?'Bienvenue dans votre espace professionnel':r==='client'?'Bienvenue dans votre espace client':'Administration HelixCar';window.scrollTo(0,0);await HCNotifications.connect();};
    window.dispatchEvent(new CustomEvent('hc:role-ready'));
  });
  const bell=p.locator('#hc-notifs-toggle'), badge=p.locator('#hc-notifs-badge'), panel=p.locator('#hc-notifs-panel'), list=p.locator('#hc-notifs-list');
  await p.waitForFunction(()=>document.getElementById('hc-notifs-badge').textContent==='2');
  assert.equal(await badge.isVisible(),true);await bell.click();
  await p.waitForSelector('[data-notification-id="n1"]');
  assert.equal(await list.locator('.hc-notifs-item').count(),2);assert.match(await list.innerText(),/Mission attribuée/);
  assert(!await list.locator('[data-notification-id="n3"]').count());assert(!await list.locator('[data-notification-id="n5"]').count());
  assert(await p.evaluate(()=>{const r=document.getElementById('hc-notifs-panel').getBoundingClientRect();return r.left>=0&&r.right<=innerWidth+1;}));
  fs.mkdirSync('/tmp/hc-notifs-proof',{recursive:true});await p.screenshot({path:'/tmp/hc-notifs-proof/convoyeur-mobile.png'});
  await list.locator('[data-notification-id="n1"]').click();
  await p.waitForFunction(()=>qaOpened==='m1');await p.waitForFunction(()=>document.getElementById('hc-notifs-badge').textContent==='1');
  assert.equal(await panel.isVisible(),false);
  await bell.click();await p.waitForSelector('[data-notification-id="n1"]');
  assert.equal(await list.locator('[data-notification-id="n1"]').getAttribute('data-unread'),'false');
  await p.locator('#hc-notifs-clear').click();await p.waitForFunction(()=>document.getElementById('hc-notifs-badge').hidden);
  assert.equal(await p.evaluate(()=>qaWrites),2);
  await p.keyboard.press('Escape');assert.equal(await panel.isVisible(),false);
  assert(await p.locator('.topbar button').evaluateAll(bs=>bs.every(b=>b.getBoundingClientRect().width>0&&b.getBoundingClientRect().height>0)),'le bandeau fermé ne contient pas de boutons cachés');
  // Même compte, autre espace : boîte indépendante et accès client.
  await p.evaluate(()=>qaRole('client','A'));await p.waitForFunction(()=>!document.getElementById('hc-notifs-badge').hidden);
  await bell.click();await p.waitForSelector('[data-notification-id="n3"]');assert.equal(await list.locator('.hc-notifs-item').count(),1);
  await p.screenshot({path:'/tmp/hc-notifs-proof/client-mobile.png'});
  await list.locator('[data-notification-id="n3"]').click();await p.waitForFunction(()=>qaOpened==='c1');
  // Réponse tardive de l'ancien espace ignorée après changement de compte.
  await p.evaluate(async()=>{window.qaDelay=170;const before=HCNotifications.refresh();await qaRole('admin','X');await before;window.qaDelay=0;});
  await bell.click();await p.waitForSelector('[data-notification-id="n4"]');
  assert.equal(await list.locator('.hc-notifs-item').count(),1);assert(!await list.locator('[data-notification-id="n3"]').count());
  await p.setViewportSize({width:1280,height:900});await p.screenshot({path:'/tmp/hc-notifs-proof/admin-desktop.png'});
  await list.locator('[data-notification-id="n4"]').click();await p.waitForFunction(()=>qaOpened==='a1');
  await p.evaluate(()=>qaRole('convoyeur','B'));await bell.click();await p.waitForSelector('[data-notification-id="n5"]');
  assert(!await list.locator('[data-notification-id="n1"]').count());
  await p.evaluate(()=>window.dispatchEvent(new Event('hc-session-fermee')));assert.equal(await panel.isVisible(),false);
  assert.equal(await list.locator('.hc-notifs-item').count(),0);assert.equal(await badge.isVisible(),false);
  // Compte sans notification : état vide réel, sans badge inventé.
  await p.setViewportSize({width:390,height:844});
  await p.evaluate(async()=>{await qaRole('convoyeur','ZERO');});
  await bell.click();await p.waitForSelector('.hc-notifs-empty-card');
  assert.equal(await p.locator('#hc-notifs-more').isVisible(),false);
  assert.match(await list.innerText(),/Vous êtes à jour/);assert.match(await list.innerText(),/mission vous sera attribuée/);
  assert.equal(await badge.isVisible(),false);
  await p.evaluate(()=>window.scrollTo(0,0));
  assert(await p.evaluate(()=>document.getElementById('hc-notifs-toggle').getBoundingClientRect().right<=innerWidth));
  assert(await p.evaluate(()=>{const n=document.getElementById('hc-notifs-panel'),c=document.querySelector('.content');return n.classList.contains('hc-notifs-inline')&&c.getBoundingClientRect().top-n.getBoundingClientRect().bottom>=23;}),'marge réelle sous le panneau mobile');
  await p.screenshot({path:'/tmp/hc-notifs-proof/aucune-notification-mobile.png'});
  await list.locator('.hc-notifs-empty-action').click();assert.equal(await p.evaluate(()=>qaPage),'convoyeur-missions');
  // Un vrai événement d'accueil reçu du serveur se lit comme les autres.
  await p.evaluate(async()=>{qaRows.push({id:'welcome',destinataire:'NEW',espace:'client',evenement:'bienvenue',cree_le:new Date().toISOString(),lu_le:null});await qaRole('client','NEW');});
  await bell.click();await p.waitForSelector('[data-notification-id="welcome"]');
  assert.match(await list.innerText(),/Votre compte client a été créé/);
  await p.screenshot({path:'/tmp/hc-notifs-proof/bienvenue-mobile.png'});
  await list.locator('[data-notification-id="welcome"]').click();await p.waitForFunction(()=>qaPage==='client-profil');
  await p.waitForFunction(()=>document.getElementById('hc-notifs-badge').hidden);
  await p.evaluate(async()=>{await qaRole('client','A');qaError=true;await HCNotifications.refresh();});
  await bell.click();await p.waitForFunction(()=>document.getElementById('hc-notifs-status').textContent.includes('Impossible'));
  assert.doesNotMatch(await list.innerText(),/candidature|attribuée/i);
  assert.deepEqual(errors,[]);
  console.log('PASS cloche réelle du dashboard à 390 et 1280 px : 3 espaces, compteur, lecture, tout lu, accès contrôlé, changement de rôle/compte, erreur et déconnexion.');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exit(1)});
