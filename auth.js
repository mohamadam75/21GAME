/* 21Game Supabase auth + demo-chip request UI. No real-money payment is processed here. */
(function(){
  const $=id=>document.getElementById(id); let isSignup=false,client=null,profile=null;
  function status(msg,err){const el=$("authStatus");if(el){el.textContent=msg||"";el.style.color=err?"#ff9a9a":"#b5e8cb";}}
  function esc(v){return String(v??"").replaceAll("&","&amp;").replaceAll("<","&lt;").replaceAll(">","&gt;").replaceAll('"',"&quot;").replaceAll("'","&#39;");}
  function setMode(signup){isSignup=signup;$("authHeading").textContent=signup?"ساخت حساب کاربری":"ورود به بازی ۲۱";$("authIntro").textContent=signup?"حساب بسازید تا وارد لابی بازی شوید.":"برای انتخاب میز وارد حساب خود شوید.";$("usernameLabel").classList.toggle("hidden",!signup);$("authUsername").classList.toggle("hidden",!signup);$("authUsername").required=signup;$("authPassword").autocomplete=signup?"new-password":"current-password";$("authSubmit").textContent=signup?"ثبت‌نام":"ورود";$("authModeToggle").textContent=signup?"قبلاً حساب دارید؟ وارد شوید":"حساب ندارید؟ ثبت‌نام کنید";status("");}
  function setWallet(n){n=Number(n||0);$("wallet").textContent=n.toLocaleString("fa-IR");if(typeof window.setAuthenticatedWallet==="function")window.setAuthenticatedWallet(n);}
  async function loadProfile(user){const r=await client.from("profiles").select("id,username,display_name,role,demo_chips").eq("id",user.id).single();if(r.error)throw r.error;profile=r.data;window.current21GameUser={id:user.id,email:user.email,...profile};$("signedInName").textContent=profile.display_name||profile.username;$("signOutBtn").classList.remove("hidden");$("authGate").classList.add("auth-hidden");$("adminPanelBtn").classList.toggle("hidden",profile.role!=="admin");$("winLossBtn").classList.toggle("hidden",profile.role!=="admin");setWallet(profile.demo_chips);window.dispatchEvent(new CustomEvent("21game:authenticated",{detail:window.current21GameUser}));}
  async function refreshProfile(){if(window.current21GameUser)await loadProfile({id:window.current21GameUser.id,email:window.current21GameUser.email});}
  window.refresh21GameProfile=refreshProfile;
  async function submitAuth(e){e.preventDefault();if(!client)return status("تنظیم Supabase کامل نیست؛ فایل SUPABASE_SETUP.md را دنبال کنید.",true);const email=$("authEmail").value.trim(),password=$("authPassword").value;$("authSubmit").disabled=true;status(isSignup?"در حال ساخت حساب...":"در حال ورود...");try{if(isSignup){const username=$("authUsername").value.trim().toLowerCase();if(!/^[a-z0-9_]{3,24}$/.test(username))throw Error("نام کاربری باید ۳ تا ۲۴ حرف انگلیسی، عدد یا زیرخط باشد.");const r=await client.auth.signUp({email,password,options:{emailRedirectTo:window.location.origin+window.location.pathname,data:{username,display_name:username}}});if(r.error)throw r.error;if(!r.data.session){status("حساب ساخته شد. ایمیل تأیید را بررسی کنید؛ سپس وارد شوید.");return;}await loadProfile(r.data.user);}else{const r=await client.auth.signInWithPassword({email,password});if(r.error)throw r.error;await loadProfile(r.data.user);}}catch(err){status(err.message||"عملیات انجام نشد.",true);}finally{$("authSubmit").disabled=false;}}
  async function requestForm(type){
    if(!window.current21GameUser){alert("ابتدا وارد حساب شوید.");return;}
    const isWithdrawal=type==="withdrawal";
    const title=isWithdrawal?"درخواست برداشت ژتون":"درخواست شارژ ژتون";
    const noticesResult=await client.from("admin_announcements").select("message,created_at").order("created_at",{ascending:false}).limit(5);
    const noticesHtml=(noticesResult.data||[]).map(n=>'<article class="user-announcement"><strong>📢 اطلاعیه مدیر</strong><p>'+esc(n.message)+'</p></article>').join("");
    const body=noticesHtml+
      '<p>'+title+'</p>'+
      '<p>موجودی فعلی: <strong>'+Number(profile?.demo_chips||0).toLocaleString("fa-IR")+' ریال · ژتون</strong></p>'+
      '<label>مقدار ژتون</label>'+
      '<input id="reqAmount" type="number" min="1" step="1" placeholder="مقدار ژتون" style="width:100%;padding:12px;margin:8px 0;border-radius:8px;background:#1c283c;color:#fff;border:0">'+
      '<label>توضیح (اختیاری)</label>'+
      '<input id="reqRef" maxlength="250" placeholder="توضیح درخواست" style="width:100%;padding:12px;margin:8px 0;border-radius:8px;background:#1c283c;color:#fff;border:0">'+
      '<p style="font-size:12px;color:#f3c77b;line-height:1.8">ژتون‌ها فقط برای استفاده در بازی هستند و قابل تبدیل به پول واقعی نیستند.</p>'+
      '<button id="reqSubmit">ثبت درخواست</button><p id="reqStatus"></p>';
    window.open21GameAccountModal(title,body);
    $("reqSubmit").onclick=async()=>{
      const amount=Number($("reqAmount").value),reference=$("reqRef").value.trim(),msg=$("reqStatus");
      if(!Number.isSafeInteger(amount)||amount<=0){msg.textContent="مقدار معتبر وارد کنید.";return;}
      if(isWithdrawal&&amount>Number(profile?.demo_chips||0)){msg.textContent="موجودی ژتون کافی نیست.";return;}
      msg.textContent="در حال ثبت درخواست...";
      $("reqSubmit").disabled=true;
      try{
        const result=await client.from("wallet_requests").insert({
          user_id:window.current21GameUser.id,
          request_type:type,
          amount,
          method:"manual",
          reference:reference||null
        });
        if(result.error)throw result.error;
        msg.textContent="درخواست ثبت شد و پس از بررسی مدیر نتیجه مشخص می‌شود.";
      }catch(error){
        msg.textContent="ثبت درخواست انجام نشد: "+(error.message||error);
      }finally{
        $("reqSubmit").disabled=false;
      }
    };
  }
  async function adminPanel(initialTab){
    if(profile?.role!=="admin")return;
    window.open21GameAccountModal("پنل مدیریت","<p>در حال بارگذاری بخش‌های مدیریت...</p>");
    const body=$("accountBody");
    const [usersRes,tablesRes,requestsRes,ledgerRes]=await Promise.all([
      client.from("profiles").select("id,username,display_name,role,demo_chips,created_at").order("created_at",{ascending:false}).limit(200),
      client.from("game_tables").select("id,stake,capacity,status").order("id"),
      client.from("wallet_requests").select("id,user_id,request_type,amount,method,reference,proof_path,status").eq("status","pending").order("created_at",{ascending:true}).limit(100),
      client.from("wallet_ledger").select("user_id,amount,entry_type").limit(10000)
    ]);
    if(usersRes.error||tablesRes.error||requestsRes.error||ledgerRes.error){body.textContent="خطا در بارگذاری پنل: "+(usersRes.error||tablesRes.error||requestsRes.error||ledgerRes.error).message;return;}
    const users=usersRes.data||[],tables=tablesRes.data||[],reqs=requestsRes.data||[],ledger=ledgerRes.data||[];
    const stats={};for(const entry of ledger){const z=stats[entry.user_id]||(stats[entry.user_id]={charged:0,lost:0,won:0,bankStake:0,bankRefund:0});if(entry.entry_type==="admin_credit")z.charged+=Math.max(0,Number(entry.amount)||0);if(entry.entry_type==="game_loss")z.lost+=Math.abs(Number(entry.amount)||0);if(entry.entry_type==="game_win")z.won+=Math.max(0,Number(entry.amount)||0);if(entry.entry_type==="game_stake")z.bankStake+=Number(entry.amount)||0;if(entry.entry_type==="refund")z.bankRefund+=Number(entry.amount)||0;}for(const z of Object.values(stats)){const bankNet=z.bankStake+z.bankRefund;if(bankNet>0)z.won+=bankNet;else z.lost+=Math.abs(bankNet);}
    const userCard=u=>{const z=stats[u.id]||{charged:0,lost:0,won:0,wins:0,losses:0};return '<article class="user-row admin-user-card"><strong>'+esc(u.display_name||u.username)+'</strong><small>@'+esc(u.username)+' · '+esc(u.role)+'</small><div class="user-financials"><span>موجودی <b>'+Number(u.demo_chips).toLocaleString("fa-IR")+' ریال</b></span><span>شارژ کل <b>'+z.charged.toLocaleString("fa-IR")+' ریال</b></span><span>باخت کل <b>'+z.lost.toLocaleString("fa-IR")+' ریال</b></span><span>برد کل <b>'+z.won.toLocaleString("fa-IR")+' ریال</b></span><span>سود خالص <b>'+(z.won-z.lost).toLocaleString("fa-IR")+' ریال</b></span></div><label>تغییر موجودی (+ شارژ / − کسر)</label><input type="number" id="chip-adjust-'+u.id+'" placeholder="مبلغ به ریال (+ یا -)"><input id="chip-note-'+u.id+'" placeholder="دلیل تغییر موجودی"><button data-adjust-user="'+u.id+'">ثبت تغییر ژتون</button></article>';};
    const names=Object.fromEntries(users.map(u=>[u.id,u.display_name||u.username]));
    const deposits=reqs.filter(x=>x.request_type==="chip_topup");
    const withdrawals=reqs.filter(x=>x.request_type==="withdrawal");
    const requestCard=(x,isDeposit)=>'<article class="admin-request-card"><div class="admin-request-top"><strong>'+esc(names[x.user_id]||"کاربر")+'</strong><span class="admin-request-amount">'+Number(x.amount).toLocaleString("fa-IR")+' ریال · ژتون</span></div><div class="admin-request-meta">'+(isDeposit?"درخواست شارژ ژتون":"درخواست برداشت ژتون")+' · '+esc(x.method||"—")+'</div><p class="admin-request-reference">'+esc(x.reference||"بدون توضیح یا شماره پیگیری")+'</p>'+(isDeposit&&x.proof_path?'<div id="proof-'+x.id+'" class="admin-proof"></div>':"")+'<div class="admin-request-actions"><button class="admin-approve" data-review="'+x.id+'" data-approve="true">تأیید درخواست</button><button class="admin-reject" data-review="'+x.id+'" data-approve="false">رد درخواست</button></div></article>';
    body.innerHTML=
      '<nav class="admin-tabs" aria-label="بخش‌های مدیریت">'+
        '<button class="admin-tab active" data-admin-tab="tables">🃏 مدیریت میزها</button>'+
        '<button class="admin-tab" data-admin-tab="withdrawals">💸 تأیید برداشت ژتون <span>'+withdrawals.length+'</span></button>'+
        '<button class="admin-tab" data-admin-tab="deposits">🪙 تأیید شارژ ژتون <span>'+deposits.length+'</span></button>'+
        '<button class="admin-tab" data-admin-tab="users">👥 کاربران و ژتون</button>'+
        '<button class="admin-tab" data-admin-tab="announcements">📢 اطلاعیه‌ها</button><button class="admin-tab" data-admin-tab="reports">📊 گزارش برد و باخت</button>'+
      '</nav>'+
      '<section class="admin-section active" data-admin-section="tables"><div class="admin-section-heading"><div><h3>مدیریت میزها</h3><p>مبلغ پایه، ظرفیت و وضعیت هر میز را جداگانه تنظیم کنید.</p></div><span class="admin-count">'+tables.length+' میز</span></div><div class="admin-table-grid">'+tables.map(t=>'<article class="settings-card admin-table-card"><div class="admin-table-title"><strong>میز شماره '+t.id+'</strong><span class="admin-table-status '+(t.status==="waiting"?"is-active":"is-off")+'">'+(t.status==="waiting"?"فعال":"غیرفعال")+'</span></div><label>مبلغ پایه ژتون</label><input type="number" min="1" id="stake-'+t.id+'" value="'+Number(t.stake)+'"><label>ظرفیت میز</label><select id="capacity-'+t.id+'">'+[2,3,4,5,6].map(n=>'<option value="'+n+'" '+(n===t.capacity?'selected':'')+'>'+n+' نفر</option>').join('')+'</select><label>وضعیت میز</label><select id="table-status-'+t.id+'"><option value="waiting" '+(t.status==="waiting"?'selected':'')+'>فعال</option><option value="maintenance" '+(t.status==="maintenance"?'selected':'')+'>غیرفعال / تعمیرات</option></select><button data-save-table="'+t.id+'">ذخیره تغییرات میز</button></article>').join("")+'</div></section>'+
      '<section class="admin-section" data-admin-section="withdrawals"><div class="admin-section-heading"><div><h3>تأیید برداشت ژتون</h3><p>درخواست‌های کسر ژتون در انتظار بررسی مدیر.</p></div><span class="admin-count">'+withdrawals.length+' درخواست</span></div>'+(withdrawals.length?'<div class="admin-request-list">'+withdrawals.map(x=>requestCard(x,false)).join("")+'</div>':'<div class="admin-empty"><span>✓</span><strong>درخواست برداشت ژتونِ در انتظار ندارید</strong><p>درخواست‌های جدید در این بخش نمایش داده می‌شوند.</p></div>')+'</section>'+
      '<section class="admin-section" data-admin-section="deposits"><div class="admin-section-heading"><div><h3>تأیید شارژ ژتون</h3><p>درخواست‌های شارژ ژتون در انتظار بررسی مدیر.</p></div><span class="admin-count">'+deposits.length+' درخواست</span></div>'+(deposits.length?'<div class="admin-request-list">'+deposits.map(x=>requestCard(x,true)).join("")+'</div>':'<div class="admin-empty"><span>✓</span><strong>درخواست شارژ ژتونِ در انتظار ندارید</strong><p>درخواست‌های جدید در این بخش نمایش داده می‌شوند.</p></div>')+'</section>'+
      '<section class="admin-section" data-admin-section="users"><div class="admin-section-heading"><div><h3>کاربران و موجودی ژتون</h3><p>مدیریت موجودی کاربران.</p></div><span class="admin-count">'+users.length+' کاربر</span></div>'+(users.length?users.map(userCard).join(""):'<p>کاربری پیدا نشد.</p>')+'</section>';
    body.innerHTML+="<section class=\"admin-section\" data-admin-section=\"reports\"><div class=\"admin-section-heading\"><div><h3>گزارش برد و باخت همه بازیکنان</h3><p>سود و زیان شامل نتیجه دست‌ها و تسویه نهایی بانکداری است؛ شارژ حساب و تغییرات مدیریتی محاسبه نشده‌اند.</p></div><span class=\"admin-count\">"+users.length+" بازیکن</span></div><div class=\"win-loss-table-wrap\"><table class=\"win-loss-table\"><thead><tr><th>بازیکن</th><th>مجموع برد و سود</th><th>مجموع باخت و زیان</th><th>سود / زیان خالص</th></tr></thead><tbody>"+users.map(u=>{const z=stats[u.id]||{won:0,lost:0};const net=z.won-z.lost;return "<tr><td>"+esc(u.display_name||u.username)+"</td><td>"+z.won.toLocaleString("fa-IR")+" ریال</td><td>"+z.lost.toLocaleString("fa-IR")+" ریال</td><td class=\""+(net>=0?"net-positive":"net-negative")+"\">"+(net>0?"+":"")+net.toLocaleString("fa-IR")+" ریال</td></tr>";}).join("")+"</tbody></table></div></section>";
    body.innerHTML+='<section class="admin-section" data-admin-section="announcements"><div class="admin-section-heading"><div><h3>اطلاعیه‌های مدیر</h3><p>پیام‌های این بخش برای همه کاربران در قسمت درخواست شارژ نمایش داده می‌شود.</p></div></div><textarea id="adminAnnouncementText" maxlength="1000" placeholder="متن اطلاعیه برای همه کاربران"></textarea><button id="publishAnnouncement">انتشار اطلاعیه</button></section>';
    const publishAnnouncement=$("publishAnnouncement");if(publishAnnouncement)publishAnnouncement.onclick=async()=>{const message=$("adminAnnouncementText").value.trim();if(!message)return alert("متن اطلاعیه را بنویسید.");publishAnnouncement.disabled=true;const z=await client.from("admin_announcements").insert({message,created_by:window.current21GameUser.id});publishAnnouncement.disabled=false;if(z.error){alert("انتشار اطلاعیه انجام نشد: "+z.error.message);return;}alert("اطلاعیه منتشر شد.");$("adminAnnouncementText").value="";};
    body.querySelectorAll("[data-admin-tab]").forEach(tab=>tab.onclick=()=>{
      body.querySelectorAll("[data-admin-tab]").forEach(x=>x.classList.toggle("active",x===tab));
      body.querySelectorAll("[data-admin-section]").forEach(x=>x.classList.toggle("active",x.dataset.adminSection===tab.dataset.adminTab));
    });
    if(initialTab){const target=body.querySelector('[data-admin-tab="'+initialTab+'"]');if(target)target.click();}
    for(const req of deposits){if(req.proof_path){const signed=await client.storage.from("payment-proofs").createSignedUrl(req.proof_path,3600);const host=$("proof-"+req.id);if(host&&!signed.error)host.innerHTML='<a target="_blank" rel="noopener" href="'+esc(signed.data.signedUrl)+'">مشاهده تصویر رسید</a><img class="payment-proof-preview" src="'+esc(signed.data.signedUrl)+'" alt="تصویر رسید واریز">';}}
    body.querySelectorAll("[data-save-table]").forEach(b=>b.onclick=async()=>{
      const id=Number(b.dataset.saveTable),stake=Number($("stake-"+id).value),capacity=Number($("capacity-"+id).value),status=$("table-status-"+id).value;
      if(!Number.isSafeInteger(stake)||stake<1){alert("مبلغ میز معتبر نیست.");return;}
      b.disabled=true;const z=await client.rpc("admin_update_table",{p_table_id:id,p_stake:stake,p_capacity:capacity,p_status:status});b.disabled=false;
      if(z.error){alert("ذخیره نشد: "+z.error.message);return;}await refreshOccupancy();await adminPanel();
    });
    body.querySelectorAll("[data-adjust-user]").forEach(b=>b.onclick=async()=>{
      const id=b.dataset.adjustUser,amount=Number($("chip-adjust-"+id).value),note=$("chip-note-"+id).value.trim();
      if(!Number.isSafeInteger(amount)||amount===0){alert("مبلغ تغییر ژتون را با علامت مثبت یا منفی وارد کنید.");return;}
      b.disabled=true;const z=await client.rpc("admin_adjust_user_chips",{p_user_id:id,p_amount:amount,p_note:note});b.disabled=false;
      if(z.error){alert("تغییر موجودی انجام نشد: "+z.error.message);return;}await adminPanel();await refreshProfile();
    });
    body.querySelectorAll("[data-review]").forEach(b=>b.onclick=async()=>{
      const action=b.dataset.approve==="true"?"تأیید":"رد";
      if(!confirm("از "+action+" این درخواست مطمئن هستید؟"))return;
      b.disabled=true;const z=await client.rpc("admin_review_wallet_request",{p_request_id:b.dataset.review,p_approve:b.dataset.approve==="true",p_note:"بررسی از پنل مدیر"});
      if(z.error){alert("انجام نشد: "+z.error.message);b.disabled=false;return;}await adminPanel();await refreshProfile();
    });
  }
  async function profileSettings(){
    if(!window.current21GameUser)return alert("ابتدا وارد حساب شوید.");
    const p=window.current21GameUser;
    window.open21GameAccountModal("تنظیمات حساب کاربری",'<div class="settings-card"><label>نام کاربری (۳ تا ۲۴ حرف انگلیسی، عدد یا زیرخط)</label><input id="profileUsername" maxlength="24" value="'+esc(p.username||"")+'"><label>نام نمایشی</label><input id="profileDisplayName" maxlength="40" value="'+esc(p.display_name||"")+'"><button id="saveProfileBtn">ذخیره تغییرات</button><p id="profileSaveStatus"></p></div>');
    $("saveProfileBtn").onclick=async()=>{
      const username=$("profileUsername").value.trim().toLowerCase(),display_name=$("profileDisplayName").value.trim();
      const msg=$("profileSaveStatus");$("saveProfileBtn").disabled=true;msg.textContent="در حال ذخیره...";
      const z=await client.rpc("user_update_profile",{p_username:username,p_display_name:display_name||null});$("saveProfileBtn").disabled=false;
      if(z.error){msg.textContent="ذخیره نشد: "+z.error.message;return;}
      profile=z.data;window.current21GameUser={...window.current21GameUser,...z.data};$("signedInName").textContent=z.data.display_name||z.data.username;
      msg.textContent="تغییرات ذخیره شد.";
      window.dispatchEvent(new CustomEvent("21game:profile-updated",{detail:window.current21GameUser}));
    };
  }
  async function init(){try{const url=window.SUPABASE_URL,key=window.SUPABASE_ANON_KEY;if(!url||!key||url.includes("YOUR_SUPABASE")||key.includes("YOUR_SUPABASE")){status("تنظیمات اتصال Supabase پیدا نشد. فایل supabase-config.js را بررسی کنید.",true);return;}if(!/^https:\/\/[a-z0-9-]+\.supabase\.co$/i.test(url)){status("آدرس پروژه Supabase معتبر نیست؛ مقدار SUPABASE_URL را بررسی کنید.",true);return;}const ready=window.__21SupabaseLibraryReady?await window.__21SupabaseLibraryReady:!!window.supabase?.createClient;if(!ready||!window.supabase?.createClient){status("کتابخانه اتصال بازی بارگذاری نشد. اینترنت یا مسدود بودن CDN را بررسی کنید و صفحه را دوباره باز کنید.",true);return;}client=window.supabase.createClient(url,key);window.supabase21Game=client;const r=await client.auth.getSession();if(r.error){status("خطای ارتباط با Supabase: "+(r.error.message||"نامشخص"),true);return;}if(r.data.session){try{await loadProfile(r.data.session.user);}catch(e){status("ورود انجام شد، اما پروفایل بارگذاری نشد: "+(e.message||"خطای دسترسی به profiles"),true);}}client.auth.onAuthStateChange(async(_ev,s)=>{if(s&&!window.current21GameUser){try{await loadProfile(s.user);}catch(e){status("خطا در بارگذاری پروفایل: "+(e.message||"نامشخص"),true);}}});}catch(e){status("راه‌اندازی اتصال بازی ناموفق بود: "+(e.message||"خطای ناشناخته"),true);}}
  window.open21GameAccountModal=(title,body)=>{$("accountTitle").textContent=title;$("accountBody").innerHTML=body;$("accountModal").classList.remove("hidden");};
  window.addEventListener("DOMContentLoaded",()=>{$("authForm").addEventListener("submit",submitAuth);$("authModeToggle").addEventListener("click",()=>setMode(!isSignup));$("signOutBtn").addEventListener("click",async()=>{if(client)await client.auth.signOut();profile=null;window.current21GameUser=null;$("signedInName").textContent="مهمان";$("signOutBtn").classList.add("hidden");$("adminPanelBtn").classList.add("hidden");$("winLossBtn").classList.add("hidden");setWallet(0);$("authGate").classList.remove("auth-hidden");setMode(false);});$("chipRequestBtn").addEventListener("click",()=>requestForm("chip_topup"));$("withdrawBtn").addEventListener("click",()=>requestForm("withdrawal"));$("adminPanelBtn").addEventListener("click",()=>adminPanel());$("winLossBtn").addEventListener("click",()=>{$("sideMenu").classList.remove("open");$("menuOverlay").classList.remove("show");adminPanel("reports");});$("profileSettingsBtn").addEventListener("click",profileSettings);$("balanceBtn").addEventListener("click",()=>requestForm("chip_topup"));init();});
})();
/* Live lobby, private hand display, shared chat and WebRTC voice. */
(function(){
  const $=id=>document.getElementById(id);
  let channel=null, chatChannel=null, voiceChannel=null, seatedTable=null, spectatorTable=null, spectatorChannel=null, presenceTimer=null, actionInFlight=false, autoTurnTimer=null, autoTurnTimerKey=null;
  let voiceEnabled=false, localStream=null,autoTickInFlight=false,lobbyRenderTimer=null;
  let timerUiInterval=null,lastGameView=null,lastSeatsView=[],lastTableIndex=null,serverClockOffset=0;
  let visualTableId=null, visualRound=null, lastVisualBankAmount=null, renderSequence=0, autoTickTimer=null;
  const seenCardKeys=new Set();
  let newCardDealtThisRender=false;
  let pauseKickTimer=null, pausedTableId=null;
  function clearPauseKickTimer(){if(pauseKickTimer)clearTimeout(pauseKickTimer);pauseKickTimer=null;pausedTableId=null;}
  function schedulePauseKick(tableId){
    clearPauseKickTimer();pausedTableId=tableId;
    pauseKickTimer=setTimeout(async()=>{
      if(pausedTableId!==tableId||seatedTable!==tableId)return;
      try{
        const {error}=await window.supabase21Game.rpc("game_kick_paused_player",{p_table_id:tableId});
        if(error)throw error;
        clearPauseKickTimer();
        clearVoiceConnections(true);
        for(const ch of [channel,chatChannel,voiceChannel])if(ch)await window.supabase21Game.removeChannel(ch);
        channel=null;chatChannel=null;voiceChannel=null;voiceChannelReady=false;seatedTable=null;
        $("leaveOnlineTable").classList.add("hidden");$("pauseOnlineTable").classList.add("hidden");$("modal").classList.add("hidden");
        await refreshOccupancy();
        alert("به دلیل ۵ دقیقه عدم حضور، از میز خارج شدید.");
      }catch(e){console.error("Auto kick after pause failed",e);}
    },5*60*1000);
  }
  const peers=new Map(), audioEls=new Map(), pendingIceCandidates=new Map();
  let voiceChannelReady=false, cachedIceServers=null, iceServersExpiresAt=0;
  async function getVoiceIceServers(forceRefresh=false){
    if(!forceRefresh&&cachedIceServers&&iceServersExpiresAt>Date.now()+60_000)return cachedIceServers;
    const {data,error}=await window.supabase21Game.functions.invoke("voice-ice-servers",{
      body:{room:"table-"+seatedTable,initiator_client:window.current21GameUser?.id}
    });
    if(error)throw new Error(error.message||"دریافت اعتبارنامه TURN انجام نشد.");
    const servers=data?.iceServers,expiresAt=Date.parse(data?.expiresAt||"");
    if(!Array.isArray(servers)||!servers.length||!Number.isFinite(expiresAt)||expiresAt<=Date.now()+60_000){
      throw new Error("اعتبارنامه TURN معتبر یا به‌اندازه کافی تازه نیست.");
    }
    cachedIceServers=servers;
    iceServersExpiresAt=expiresAt;
    return cachedIceServers;
  }
  async function syncVoicePeers(){
    if(!voiceEnabled||!seatedTable||!voiceChannelReady)return;
    const {data,error}=await window.supabase21Game.from("table_seats").select("user_id").eq("table_id",seatedTable);
    if(error)throw error;
    const ids=new Set((data||[]).map(row=>row.user_id).filter(id=>id&&id!==window.current21GameUser?.id));
    for(const id of peers.keys())if(!ids.has(id)){closePeer(id);pendingIceCandidates.delete(id);}
    for(const id of ids){
      if(peers.has(id))continue;
      if(window.current21GameUser.id<id)await makePeer(id,true);
      else await sendVoiceSignal(id,{kind:"hello"});
    }
  }
  function clearVoiceConnections(notify=false){
    if(notify)for(const id of peers.keys())sendVoiceSignal(id,{kind:"bye"});
    [...peers.keys()].forEach(closePeer);
    pendingIceCandidates.clear();
    if(localStream)localStream.getTracks().forEach(track=>track.stop());
    localStream=null;voiceEnabled=false;
    const button=$("voiceBtn"),note=$("voiceNote");
    if(button){button.classList.remove("active");button.textContent="🎙 وویس";}
    if(note)note.textContent="وویس خاموش است.";
  }
  async function flushIceCandidates(id,pc){
    const queued=pendingIceCandidates.get(id)||[];
    pendingIceCandidates.delete(id);
    for(const candidate of queued){
      try{await pc.addIceCandidate(candidate);}catch(e){console.warn("ICE candidate:",e);}
    }
  }
  let stakes=[200000,300000,400000,500000,500000,600000,700000,800000,900000,1000000];
  let tableStatuses=Array(10).fill("waiting"),tableCapacities=Array(10).fill(6);
  function cash(n){return Number(n||0).toLocaleString("fa-IR");}
  function escapeHtml(v){return String(v??"").replaceAll("&","&amp;").replaceAll("<","&lt;").replaceAll(">","&gt;").replaceAll('"',"&quot;").replaceAll("'","&#39;");}
  function cardHtml(card,small=false,animate=false,index=0){
    if(!card)return "";
    const red=["♥","♦"].includes(card.suit);
    const motion=animate?' deal-in" style="--deal-delay:'+Math.min(index,5)*75+'ms':'';
    return '<span class="playing-card '+(red?"red":"black")+(small?" mini":"")+motion+'"><span class="rank">'+escapeHtml(card.rank)+'</span><span class="suit">'+escapeHtml(card.suit)+'</span></span>';
  }
  function renderCardList(cards,small,userId,unwrap=false){
    return (cards||[]).map((entry,index)=>{
      const card=unwrap?entry?.card:entry;
      if(!card)return "";
      const key=[visualTableId,visualRound,userId,index,card.rank,card.suit].join(":");
      const animate=!seenCardKeys.has(key);
      seenCardKeys.add(key);
      if(animate)newCardDealtThisRender=true;
      return cardHtml(card,small,animate,index);
    }).join("");
  }
  function animateChipTransfer(fromEl,toEl){
    const table=$("seats")?.closest(".poker-table");
    if(!table||!fromEl||!toEl)return;
    const tableRect=table.getBoundingClientRect();
    const from=fromEl.getBoundingClientRect(),to=toEl.getBoundingClientRect();
    const startX=from.left+from.width/2-tableRect.left-12;
    const startY=from.top+from.height/2-tableRect.top-12;
    const deltaX=to.left+to.width/2-from.left-from.width/2;
    const deltaY=to.top+to.height/2-from.top-from.height/2;
    for(let i=0;i<3;i++){
      const chip=document.createElement("span");
      chip.className="chip-flight-token chip-"+(i%4);
      chip.style.left=(startX+(i-1)*9)+"px";
      chip.style.top=(startY+(i-1)*5)+"px";
      chip.style.setProperty("--flight-x",deltaX+"px");
      chip.style.setProperty("--flight-y",deltaY+"px");
      chip.style.animationDelay=(i*65)+"ms";
      table.appendChild(chip);
      setTimeout(()=>chip.remove(),950);
    }
  }
  async function refreshOccupancy(){
    const client=window.supabase21Game;if(!client)return;
    if(window.current21GameUser){try{await client.rpc("game_cleanup_stale_players");}catch(e){console.warn("presence cleanup:",e);}}
    const [seatResult,tableResult]=await Promise.all([client.from("table_seats").select("table_id"),client.from("game_tables").select("id,stake,capacity,status").order("id")]);
    const data=seatResult.data,error=seatResult.error;if(error)return;
    if(tableResult.data?.length){stakes=Array(10).fill(0);tableStatuses=Array(10).fill("waiting");tableCapacities=Array(10).fill(6);tableResult.data.forEach(t=>{stakes[t.id-1]=Number(t.stake);tableStatuses[t.id-1]=t.status;tableCapacities[t.id-1]=Number(t.capacity);});window.update21GameTables?.(tableResult.data);}
    const counts=Array(10).fill(0);
    (data||[]).forEach(row=>{const i=Number(row.table_id)-1;if(i>=0&&i<counts.length)counts[i]++;});
    counts.forEach((n,i)=>{const el=$("onlineCount"+i);if(el)el.textContent="آنلاین: "+cash(n)+" نفر";});
  }
  function queueLobbyRender(tableIndex){
    if(lobbyRenderTimer)clearTimeout(lobbyRenderTimer);
    lobbyRenderTimer=setTimeout(()=>{
      lobbyRenderTimer=null;
      if(seatedTable===tableIndex+1)renderLobby(tableIndex).catch(console.error);
    },90);
  }
  function updateTurnTimer(startAt,activeUserId,playing){
    if(timerUiInterval)clearInterval(timerUiInterval);
    timerUiInterval=null;
    if(!playing||!activeUserId||!startAt)return;
    const started=Date.parse(startAt);
    if(!Number.isFinite(started))return;
    const tick=()=>{
      const elapsed=Math.max(0,(Date.now()+serverClockOffset-started)/1000);
      const remaining=Math.max(0,30-elapsed);
      const seat=[...$("seats").querySelectorAll(".seat")].find(el=>el.dataset.userId===activeUserId);
      if(!seat)return;
      seat.style.setProperty("--timer-angle",(remaining/30*360)+"deg");
      seat.classList.toggle("timer-danger",remaining<=5);
    };
    tick();
    timerUiInterval=setInterval(tick,100);
  }
  function showBankotOptions(){
    const game=lastGameView,seats=lastSeatsView,tableIndex=lastTableIndex;
    if(!game||!seatedTable||!window.current21GameUser)return;
    const stake=Number(stakes[tableIndex]||0);
    const me=window.current21GameUser.id;
    const player=seats.find(x=>x.user_id===me);
    const wallet=Number(player?.profiles?.demo_chips||0);
    const max=Math.max(0,Math.min(Math.floor(Number(game.bank_amount||0)/stake),Math.floor(wallet/stake)));
    const box=$("cardChoices");
    box.innerHTML="";
    if(!max){box.textContent="موجودی بانک یا کیف پول برای شرط بیشتر کافی نیست.";return;}
    const hint=document.createElement("span");
    hint.className="bankot-hint";
    hint.textContent="مقدار شرط بانکت را انتخاب کن:";
    box.appendChild(hint);
    for(let n=1;n<=max;n++){
      const option=document.createElement("button");
      option.type="button";
      option.textContent=n.toLocaleString("fa-IR")+" ژتون · "+cash(n*stake)+" ریال";
      option.onclick=async()=>{
        option.disabled=true;
        const {error}=await window.supabase21Game.rpc("game_set_wager",{p_table_id:seatedTable,p_amount:n*stake});
        if(error){alert("ثبت مبلغ بانکت انجام نشد: "+error.message);option.disabled=false;return;}
        await renderLobby(tableIndex);
      };
      box.appendChild(option);
    }
  }
  function renderVotePanel(game){
    const box=$("votePanel");
    if(!box)return false;
    box.innerHTML="";
    if(game?.game_finished){
      box.classList.remove("hidden");
      const title=document.createElement("h3");title.textContent="بازی به پایان رسید";
      const note=document.createElement("p");note.textContent="تمام ژتون‌های بانک تسویه شده‌اند. برای شروع یک بازی جدید، میز را ترک کنید و دوباره وارد شوید.";
      box.append(title,note);
      return true;
    }
    const cycle=game?.cycle_vote?.status==="open";
    const time=game?.time_vote?.status==="open";
    if(!cycle&&!time){box.classList.add("hidden");return false;}
    const voteData=cycle?game.cycle_vote:game.time_vote;
    const votes=voteData?.votes||{};
    const myId=window.current21GameUser?.id;
    const myVote=myId?votes[myId]:null;
    const options=cycle
      ?[{value:"continue",label:"ادامه ترتیب فعلی"},{value:"askechi",label:"آس‌کشی مجدد"}]
      :(voteData.kind==="initial"
        ?[{value:"1h",label:"۱ ساعت دیگر"},{value:"2h",label:"۲ ساعت دیگر"},{value:"3h",label:"۳ ساعت دیگر"}]
        :[{value:"1h",label:"۱ ساعت دیگر"},{value:"2h",label:"۲ ساعت دیگر"},{value:"3h",label:"۳ ساعت دیگر"},{value:"end",label:"پایان بازی"}]);
    const title=document.createElement("h3");
    title.textContent=cycle?"چرخه بانکداری به پایان رسید":(voteData.kind==="initial"?"یک ساعت از شروع بازی گذشته است":"زمان توافق‌شده بازی به پایان رسیده است");
    const note=document.createElement("p");
    note.textContent=cycle?"همه بازیکنان رأی بدهند: ترتیب فعلی بانکداری ادامه پیدا کند یا بانکدار با آس‌کشی دوباره مشخص شود؟":(voteData.kind==="initial"?"دوستان، مایل هستید بازی چند ساعت دیگر ادامه پیدا کند؟":"بازی را تمدید می‌کنید یا به پایان می‌رسانید؟");
    const optionsBox=document.createElement("div");optionsBox.className="vote-options";
    for(const option of options){
      const count=Object.values(votes).filter(v=>v===option.value).length;
      const button=document.createElement("button");
      button.type="button";button.className="vote-option"+(myVote===option.value?" selected":"");
      button.textContent=option.label+" · "+count.toLocaleString("fa-IR")+" رأی";
      button.disabled=!!myVote;
      button.onclick=async()=>{
        button.disabled=true;
        const {error}=await window.supabase21Game.rpc("game_vote",{p_table_id:seatedTable,p_vote_type:cycle?"cycle":"time",p_choice:option.value});
        if(error){alert("ثبت رأی انجام نشد: "+error.message);button.disabled=false;return;}
        await renderLobby(lastTableIndex);
      };
      optionsBox.appendChild(button);
    }
    const progress=document.createElement("div");progress.className="vote-progress";
    progress.textContent=myVote
      ?"رأی شما ثبت شده است؛ منتظر رأی بقیه بازیکنان هستیم."
      :Object.keys(votes).length.toLocaleString("fa-IR")+" از "+lastSeatsView.length.toLocaleString("fa-IR")+" نفر رأی داده‌اند.";
    box.append(title,note,optionsBox,progress);
    box.classList.remove("hidden");
    return true;
  }
  function scheduleTurnAutoAction(){
    // Auto-play is server-authoritative; a browser timer must never bypass the two-hand limit.
    if(autoTurnTimer)clearTimeout(autoTurnTimer);
    autoTurnTimer=null;
    autoTurnTimerKey=null;
  }
  async function renderLobby(tableIndex){
    const client=window.supabase21Game, tableId=tableIndex+1;
    const sequence=++renderSequence;
    const [seatResult,gameResult]=await Promise.all([
      client.from("table_seats").select("seat_no,user_id,last_seen_at,profiles(username,display_name,demo_chips)").eq("table_id",tableId).order("seat_no"),
      client.rpc("game_my_hand",{p_table_id:tableId})
    ]);
    if(seatResult.error)throw seatResult.error;
    if(sequence!==renderSequence||seatedTable!==tableId)return;
    const seats=seatResult.data||[];
    const game=gameResult.data,gameError=gameResult.error;
    if(game?.server_now){const serverMs=Date.parse(game.server_now);if(Number.isFinite(serverMs))serverClockOffset=serverMs-Date.now();}
    const me=window.current21GameUser?.id;
    const presenceNow=Date.parse(game?.server_now||new Date().toISOString());
    const orderedSeats=[...seats].sort((a,b)=>{
      const aOnline=Number.isFinite(Date.parse(a.last_seen_at))&&presenceNow-Date.parse(a.last_seen_at)<75000;
      const bOnline=Number.isFinite(Date.parse(b.last_seen_at))&&presenceNow-Date.parse(b.last_seen_at)<75000;
      return Number(bOnline)-Number(aOnline)||a.seat_no-b.seat_no;
    });
    lastSeatsView=seats;lastTableIndex=tableIndex;
    const voteOpen=renderVotePanel(gameError?null:game);
    const nextRound=game?.round_no??"idle";
    if(visualTableId!==tableId||visualRound!==nextRound){
      visualTableId=tableId;visualRound=nextRound;lastVisualBankAmount=null;seenCardKeys.clear();
    }
    newCardDealtThisRender=false;
    $("seats").innerHTML=Array.from({length:6},(_,i)=>{
      const p=orderedSeats[i];
      if(!p)return '<div class="seat s'+i+'"><div class="avatar">＋</div><div class="name">صندلی خالی</div><div class="tag"></div><div class="cards"></div><div class="seat-balance">—</div></div>';
      const isMe=p.user_id===me, isBanker=!gameError&&game?.banker_user_id===p.user_id;
      const isActive=!gameError&&game?.active_user_id===p.user_id;
      const isOnline=Number.isFinite(Date.parse(p.last_seen_at))&&presenceNow-Date.parse(p.last_seen_at)<75000;
      const name=escapeHtml(p.profiles?.display_name||p.profiles?.username||"بازیکن");
      const privateCards=isMe&&!gameError?renderCardList(game?.my_hand||[],true,p.user_id):"";
      const revealedCards=game?.status==="settled"?renderCardList(game?.revealed_hands?.[p.user_id]||[],true,p.user_id):"";
      const isPaused=(game?.paused_users||[]).includes(p.user_id);
      const hiddenBackKey=[tableId,visualRound,p.user_id,"hidden-back"].join(":");
      const animateHiddenBack=!seenCardKeys.has(hiddenBackKey);
      if(game?.status==="playing"&&!isMe&&animateHiddenBack){seenCardKeys.add(hiddenBackKey);newCardDealtThisRender=true;}
      const hiddenBack=game?.status==="playing"&&!isMe?'<span class="card-back playing-card '+(animateHiddenBack?'deal-in':'')+'" style="--deal-delay:'+(i*55)+'ms"></span>':"";
      const shownCards=revealedCards || privateCards || hiddenBack;
      return '<div data-user-id="'+p.user_id+'" class="seat s'+i+' '+(isMe?"active ":"")+(isBanker?"banker ":"")+(isActive?"turn-active ":"")+(isPaused?"paused-player ":"")+'"><div class="avatar">'+(isBanker?"👑":"👤")+'</div><div class="name">'+name+'</div><div class="tag">'+(isBanker?"بانکدار":isPaused?"⏸ موقتاً آفلاین":isActive?"◀ نوبت فعلی":isMe?"شما":isOnline?"آنلاین":"آفلاین")+' · صندلی '+p.seat_no+'</div><div class="cards">'+shownCards+'</div><div class="seat-balance">موجودی: '+cash(p.profiles?.demo_chips||0)+' ریال · ژتون</div></div>';
    }).join("");
    lastGameView=gameError?null:game;lastSeatsView=seats;lastTableIndex=tableIndex;
    updateTurnTimer(game?.turn_started_at,game?.active_user_id,game?.status==="playing"&&!gameError);
    const statusText=gameError?"خطای دریافت وضعیت بازی: "+gameError.message:(game?.message||"در انتظار شروع بازی");
    $("status").textContent=statusText;
    $("handInfo").innerHTML=gameError?"وضعیت کارت‌ها دریافت نشد.":("آس‌کشی: "+((game?.askechi_cards||[]).map(x=>escapeHtml(x.card?.rank||"")+" "+escapeHtml(x.card?.suit||"")).join("، ")||"—")+" · کارت‌های شما: "+((game?.my_hand||[]).map(x=>cardHtml(x)).join(" ")||"—")+" · امتیاز: "+(game?.my_score||0)+" · شرط این دست: "+cash(game?.current_wager||stakes[tableIndex])+" ریال");
    if(!gameError&&newCardDealtThisRender&&window.play21Fx)window.play21Fx("card");
    $("cardChoices").innerHTML="";
    $("bankAmount").textContent=cash(game?.bank_amount??stakes[tableIndex]*3)+" ریال";
    const bankAmount=Number(game?.bank_amount??stakes[tableIndex]*3);
    const previousBankAmount=lastVisualBankAmount;
    const bankChanged=previousBankAmount===null||bankAmount!==previousBankAmount;
    const chipCount=Math.max(0,Math.min(12,Math.round(bankAmount/stakes[tableIndex])));
    $("bankChips").innerHTML=chipCount?Array.from({length:chipCount},(_,i)=>'<span class="chip-token chip-'+(i%4)+(bankChanged?' chip-arrive':'')+'" style="--chip-index:'+i+'"></span>').join(""):'<span class="empty-bank">بانک بازی</span>';
    if(bankChanged&&previousBankAmount!==null){
      const activeSeatIndex=Number(seats.find(x=>x.user_id===game?.active_user_id)?.seat_no||0)-1;
      const activeSeat=activeSeatIndex>=0?$("seats").querySelector(".s"+activeSeatIndex+" .avatar"):null;
      const bankEl=$("bankChips");
      if(bankAmount<previousBankAmount)animateChipTransfer(bankEl,activeSeat);
      else animateChipTransfer(activeSeat,bankEl);
      if(window.play21Fx)window.play21Fx("chips");
    }
    lastVisualBankAmount=bankAmount;
    $("tableInfo").textContent="مبلغ پایه: "+cash(stakes[tableIndex])+" ریال · ژتون · ظرفیت ۶ نفر · "+seats.length+" بازیکن حاضر";
    const isMyTurn=!!game&&!gameError&&game.status==="playing"&&game.active_user_id===me;
    const isPausedMe=!!me&&(game?.paused_users||[]).includes(me);
    $("drawCardBtn").dataset.action=isPausedMe?"resume":"draw";
    $("drawCardBtn").textContent=isPausedMe?"▶ بازگشت به بازی":"کارت بکش";
    scheduleTurnAutoAction(tableId,gameError?null:game,me,isMyTurn);
    const canManuallyStart=!!gameError||(!game?.game_started_at&&(!game||game.status==="waiting"));
    $("startGameBtn").classList.toggle("hidden",!canManuallyStart||voteOpen||!!game?.game_finished);
    $("startGameBtn").textContent="شروع آس‌کشی";
    $("startGameBtn").disabled=seats.length<2;
    const canActNow=isMyTurn&&!isPausedMe&&!voteOpen&&!game?.game_finished;
    const isPlayerTurn=canActNow&&!game?.is_banker;
    // بانکت is available to the active non-banker player at any point in their turn.
    // The server validates the turn, wallet and bank balances.
    $("drawCardBtn").classList.toggle("hidden",!canActNow&&!isPausedMe);
    $("drawTwoBtn").classList.toggle("hidden",!canActNow);
    $("bankotBtn").classList.toggle("hidden",!isPlayerTurn);
    $("standBtn").style.display=isPlayerTurn?"inline-block":"none";
    $("closeBankBtn").style.display=isMyTurn&&game?.is_banker&&!voteOpen&&!game?.game_finished?"inline-block":"none";
    $("handoverBankBtn").classList.toggle("hidden",!game?.is_banker||bankAmount<Number(stakes[tableIndex])*9||voteOpen||game?.game_finished);
    $("nextPlayerBtn").style.display="none";$("nextRoundBtn").style.display="none";
  }
  let lastChatIds=new Set(),hasUnreadChat=false;
  async function loadChat(){
    const client=window.supabase21Game;if(!client||!seatedTable)return;
    const {data,error}=await client.from("table_chat").select("id,user_id,message,created_at").eq("table_id",seatedTable).order("created_at",{ascending:true}).limit(100);
    if(error){$("chatMessages").textContent="پیام‌ها بارگذاری نشد: "+error.message;return;}
    const ids=[...new Set((data||[]).map(x=>x.user_id))];
    let profiles=[];
    if(ids.length){const p=await client.from("profiles").select("id,username,display_name").in("id",ids);profiles=p.data||[];}
    const names=Object.fromEntries(profiles.map(p=>[p.id,p.display_name||p.username||"بازیکن"]));
    const box=$("chatMessages");box.innerHTML="";
    (data||[]).forEach(row=>{const el=document.createElement("div");el.className="chat-msg";el.textContent=(names[row.user_id]||"بازیکن")+": "+row.message;box.appendChild(el);});
    box.scrollTop=box.scrollHeight;
  }
  async function sendChat(){
    const client=window.supabase21Game,user=window.current21GameUser,input=$("chatInput"),message=input.value.trim();
    if(!client||!user||!seatedTable){alert("برای ارسال پیام باید وارد میز شوید.");return;}
    if(!message)return;
    const {error}=await client.from("table_chat").insert({table_id:seatedTable,user_id:user.id,message:message.slice(0,500)});
    if(error){alert("ارسال پیام انجام نشد: "+error.message);return;}
    input.value="";await loadChat();
  }
  async function sendVoiceSignal(to,payload){
    if(!voiceChannel)return;
    return voiceChannel.send({type:"broadcast",event:"signal",payload:{from:window.current21GameUser.id,to,...payload}});
  }
  function closePeer(id){
    const pc=peers.get(id);if(pc){pc.onicecandidate=null;pc.ontrack=null;pc.close();peers.delete(id);}
    const audio=audioEls.get(id);if(audio){audio.srcObject=null;audio.remove();audioEls.delete(id);}
  }
  const peerSetupPromises=new Map();
  async function makePeer(id,offerer){
    if(peers.has(id))return peers.get(id);
    if(peerSetupPromises.has(id))return peerSetupPromises.get(id);
    const setup=(async()=>{
      const iceServers=await getVoiceIceServers();
      const pc=new RTCPeerConnection({iceServers,iceCandidatePoolSize:4});
      peers.set(id,pc);
      if(localStream)localStream.getTracks().forEach(track=>pc.addTrack(track,localStream));
      pc.onicecandidate=e=>{if(e.candidate)sendVoiceSignal(id,{kind:"candidate",candidate:e.candidate});};
      pc.ontrack=e=>{
        let audio=audioEls.get(id);
        if(!audio){audio=document.createElement("audio");audio.autoplay=true;audio.playsInline=true;audio.style.display="none";$("chatPanel").appendChild(audio);audioEls.set(id,audio);}
        if(e.streams?.[0])audio.srcObject=e.streams[0];
        audio.muted=false;audio.volume=1;
        audio.play().catch(()=>{$("voiceNote").textContent="برای شنیدن صدای بازیکن، یک‌بار روی صفحه لمس یا کلیک کنید."});
      };
      pc.onconnectionstatechange=()=>{
        if(pc.connectionState==="connected"){
          $("voiceNote").textContent="🎙 اتصال صوتی برقرار است.";
        }else if(pc.connectionState==="connecting"){
          $("voiceNote").textContent="در حال برقراری تماس صوتی...";
        }else if(pc.connectionState==="closed"){
          closePeer(id);
        }else if(pc.connectionState==="failed"&&voiceEnabled){
          $("voiceNote").textContent="ارتباط صوتی قطع شد؛ در حال تلاش برای اتصال مجدد...";
        }
      };
      pc.oniceconnectionstatechange=async()=>{
        if(pc.iceConnectionState!=="failed"||!voiceEnabled||!peers.has(id))return;
        try{
          const freshIceServers=await getVoiceIceServers();
          if(!peers.has(id)||pc.signalingState==="closed")return;
          pc.setConfiguration({...pc.getConfiguration(),iceServers:freshIceServers});
          pc.restartIce();
        }catch(error){console.warn("ICE restart could not refresh TURN credentials:",error);}
      };
      if(offerer){
        const offer=await pc.createOffer();await pc.setLocalDescription(offer);await sendVoiceSignal(id,{kind:"offer",sdp:pc.localDescription});
        pc.onnegotiationneeded=async()=>{
          try{
            if(pc.signalingState!=="stable")return;
            const nextOffer=await pc.createOffer();
            await pc.setLocalDescription(nextOffer);
            await sendVoiceSignal(id,{kind:"offer",sdp:pc.localDescription});
          }catch(error){console.warn("Voice renegotiation failed:",error);}
        };
      }
      return pc;
    })();
    peerSetupPromises.set(id,setup);
    try{return await setup;}finally{if(peerSetupPromises.get(id)===setup)peerSetupPromises.delete(id);}
  }
  async function handleVoiceSignal(payload){
    const me=window.current21GameUser?.id;if(!payload||payload.to!==me||payload.from===me)return;
    const from=payload.from;
    try{
      if(payload.kind==="hello"){
        if(voiceEnabled&&me<from)await makePeer(from,true);
      }else if(payload.kind==="offer"&&voiceEnabled){
        const pc=await makePeer(from,false);
        if(pc.signalingState!=="stable")await pc.setLocalDescription({type:"rollback"});
        await pc.setRemoteDescription(payload.sdp);
        await flushIceCandidates(from,pc);
        const answer=await pc.createAnswer();await pc.setLocalDescription(answer);
        await sendVoiceSignal(from,{kind:"answer",sdp:pc.localDescription});
        pc.onnegotiationneeded=async()=>{
          try{
            if(pc.signalingState!=="stable")return;
            const nextOffer=await pc.createOffer();
            await pc.setLocalDescription(nextOffer);
            await sendVoiceSignal(from,{kind:"offer",sdp:pc.localDescription});
          }catch(error){console.warn("Voice renegotiation failed:",error);}
        };
      }else if(payload.kind==="answer"&&peers.has(from)){
        const pc=peers.get(from);
        await pc.setRemoteDescription(payload.sdp);
        await flushIceCandidates(from,pc);
      }else if(payload.kind==="candidate"&&payload.candidate){
        const pc=peers.get(from);
        if(pc?.remoteDescription)await pc.addIceCandidate(payload.candidate);
        else pendingIceCandidates.set(from,[...(pendingIceCandidates.get(from)||[]),payload.candidate]);
      }else if(payload.kind==="bye"){closePeer(from);pendingIceCandidates.delete(from);}
    }catch(e){console.warn("voice signaling:",e);}
  }
  async function toggleVoice(){
    if(voiceEnabled){
      voiceEnabled=false;
      clearVoiceConnections(true);
      return;
    }
    if(!seatedTable){alert("ابتدا وارد یک میز شوید.");return;}
    if(!navigator.mediaDevices?.getUserMedia||!window.RTCPeerConnection){alert("مرورگر شما تماس صوتی را پشتیبانی نمی‌کند.");return;}
    if(!voiceChannelReady){alert("اتصال صوتی میز هنوز آماده نیست؛ چند لحظه صبر کنید و دوباره بزنید.");return;}
    try{
      $("voiceNote").textContent="در حال آماده‌سازی سرور تماس...";
      await getVoiceIceServers();
      localStream=await navigator.mediaDevices.getUserMedia({audio:{echoCancellation:true,noiseSuppression:true,autoGainControl:true},video:false});voiceEnabled=true;
      $("voiceBtn").classList.add("active");$("voiceBtn").textContent="🎙 قطع وویس";
      $("voiceNote").textContent="میکروفون فعال شد؛ در انتظار اتصال بازیکنان دیگر...";
      await syncVoicePeers();
      if(!peers.size)$("voiceNote").textContent="میکروفون روشن است؛ منتظر فعال شدن وویس بازیکنان دیگر هستیم.";
    }catch(e){clearVoiceConnections(false);$("voiceNote").textContent="راه‌اندازی TURN ناموفق بود؛ تنظیمات سرور تماس را بررسی کنید.";alert("فعال‌سازی تماس صوتی انجام نشد: "+(e.message||e));}
  }
  async function setupTableChannels(tableId,i){
    const client=window.supabase21Game;
    if(presenceTimer)clearInterval(presenceTimer);
    const sendPresence=async()=>{if(seatedTable!==tableId)return;const {error}=await client.rpc("game_presence_heartbeat",{p_table_id:tableId});if(error)console.warn("presence heartbeat:",error.message);};
    await sendPresence();
    presenceTimer=setInterval(sendPresence,30000);
    if(channel)await client.removeChannel(channel);
    if(chatChannel)await client.removeChannel(chatChannel);
    if(voiceChannel)await client.removeChannel(voiceChannel);
    voiceChannelReady=false;
    channel=client.channel("table-seats-"+tableId)
      .on("postgres_changes",{event:"*",schema:"public",table:"table_seats",filter:"table_id=eq."+tableId},()=>{queueLobbyRender(i);refreshOccupancy();if(voiceEnabled)syncVoicePeers().catch(e=>console.warn("voice peer sync:",e));})
      .on("postgres_changes",{event:"*",schema:"public",table:"table_public_state",filter:"table_id=eq."+tableId},()=>queueLobbyRender(i))
      .subscribe();
    if(autoTickTimer)clearInterval(autoTickTimer);
    autoTickTimer=setInterval(async()=>{
      if(seatedTable!==tableId||autoTickInFlight)return;
      const me=window.current21GameUser?.id;
      const now=Date.now()+serverClockOffset;
      const liveSeats=lastSeatsView.filter(p=>Number.isFinite(Date.parse(p.last_seen_at))&&now-Date.parse(p.last_seen_at)<75000).sort((a,b)=>a.seat_no-b.seat_no);
      // Only the lowest-seat online client drives server-side auto-advance.
      // This prevents every connected player from locking the same game row every second.
      if(!liveSeats.length||liveSeats[0].user_id!==me)return;
      autoTickInFlight=true;
      try{
        const {data:state,error:stateError}=await client.rpc("game_my_hand",{p_table_id:tableId});
        if(stateError)throw stateError;
        const votePending=state?.cycle_vote?.status==="open"||state?.time_vote?.status==="open";
        const canAutoStart=state?.game_started_at&&!state?.game_finished&&!votePending&&Date.now()+serverClockOffset-Date.parse(state.turn_started_at||"")>=3500&&(
          (state.status==="settled"&&state.banker_user_id)||
          (state.status==="waiting"&&(state.pending_banker_id||state.vote_result==="askechi"))
        );
        if(canAutoStart){
          const {error:startError}=await client.rpc("game_action",{p_table_id:tableId,p_action:"start"});
          if(!startError)queueLobbyRender(i);
        }
        const {data,error}=await client.rpc("game_auto_advance",{p_table_id:tableId});
        if(error)console.warn("auto turn tick:",error.message);
        if(data?.advanced)queueLobbyRender(i);
      }catch(e){console.warn("auto turn tick failed",e);}
      finally{autoTickInFlight=false;}
    },1500);
    chatChannel=client.channel("table-chat-"+tableId)
      .on("postgres_changes",{event:"INSERT",schema:"public",table:"table_chat",filter:"table_id=eq."+tableId},payload=>{if(payload.new?.user_id!==window.current21GameUser?.id&&$("chatPanel").classList.contains("hidden")){$("chatUnreadDot").classList.remove("hidden");hasUnreadChat=true;}loadChat();}).subscribe();
    voiceChannel=client.channel("voice-table-"+tableId,{config:{private:true,broadcast:{self:false,ack:true}}}).on("broadcast",{event:"signal"},({payload})=>handleVoiceSignal(payload));
    await new Promise(resolve=>{let done=false;voiceChannel.subscribe(status=>{
      if(status==="SUBSCRIBED"){voiceChannelReady=true;if(!done){done=true;resolve();}}
      if(status==="CHANNEL_ERROR"||status==="TIMED_OUT"){voiceChannelReady=false;if(!done){done=true;resolve();}$("voiceNote").textContent="خطای اتصال وویس؛ ارتباط Realtime سوپابیس برقرار نشد.";}
      if(status==="CLOSED")voiceChannelReady=false;
    });});
    await loadChat();
  }
  async function renderSpectatorLobby(tableId){
    const client=window.supabase21Game;
    const [seatResult,stateResult]=await Promise.all([
      client.from("table_seats").select("seat_no,user_id,last_seen_at,profiles(username,display_name,demo_chips)").eq("table_id",tableId).order("seat_no"),
      client.from("table_public_state").select("status,banker_user_id,active_user_id,bank_amount,round_no,public_message,updated_at").eq("table_id",tableId).maybeSingle()
    ]);
    if(seatResult.error)throw seatResult.error;
    if(stateResult.error)throw stateResult.error;
    if(spectatorTable!==tableId)return;
    const seats=seatResult.data||[],state=stateResult.data||{};
    const spectatorNow=Date.now();
    const orderedSeats=[...seats].sort((a,b)=>{
      const aOnline=Number.isFinite(Date.parse(a.last_seen_at))&&spectatorNow-Date.parse(a.last_seen_at)<75000;
      const bOnline=Number.isFinite(Date.parse(b.last_seen_at))&&spectatorNow-Date.parse(b.last_seen_at)<75000;
      return Number(bOnline)-Number(aOnline)||a.seat_no-b.seat_no;
    });
    $("seats").innerHTML=Array.from({length:6},(_,i)=>{
      const p=orderedSeats[i];
      if(!p)return '<div class="seat s'+i+'"><div class="avatar">＋</div><div class="name">صندلی خالی</div><div class="tag"></div><div class="cards"></div></div>';
      const banker=state.banker_user_id===p.user_id,active=state.active_user_id===p.user_id;
      const online=Number.isFinite(Date.parse(p.last_seen_at))&&spectatorNow-Date.parse(p.last_seen_at)<75000;
      const name=escapeHtml(p.profiles?.display_name||p.profiles?.username||"بازیکن");
      const cards=state.status==="playing"?'<span class="card-back playing-card"></span>':"";
      return '<div data-user-id="'+p.user_id+'" class="seat s'+i+' '+(banker?"banker ":"")+(active?"turn-active ":"")+'"><div class="avatar">'+(banker?"👑":"👤")+'</div><div class="name">'+name+'</div><div class="tag">'+(banker?"بانکدار":active?"◀ نوبت فعلی":online?"آنلاین":"آفلاین")+' · صندلی '+p.seat_no+'</div><div class="cards">'+cards+'</div><div class="seat-balance">موجودی: '+cash(p.profiles?.demo_chips||0)+' · ژتون</div></div>';
    }).join("");
    updateTurnTimer(state.updated_at,state.active_user_id,state.status==="playing");
    $("status").textContent=state.public_message|| (state.status==="playing"?"بازی در جریان است":"در انتظار شروع بازی");
    $("bankAmount").textContent=cash(state.bank_amount||0)+" ریال";
    $("bankChips").textContent=state.bank_amount? "🪙 ژتون‌های بانک":"—";
    $("tableInfo").textContent="مبلغ پایه: "+cash(stakes[tableId-1])+" ریال · "+seats.length+" بازیکن حاضر · حالت تماشا";
    $("handInfo").textContent="شما فقط تماشاگر هستید؛ امکان کشیدن کارت یا تغییر بازی ندارید.";
    $("cardChoices").innerHTML="";
    $("votePanel").classList.add("hidden");
    ["startGameBtn","drawCardBtn","drawTwoBtn","bankotBtn","standBtn","closeBankBtn","handoverBankBtn","nextPlayerBtn","nextRoundBtn"].forEach(id=>$(id).classList.add("hidden"));
    $("leaveOnlineTable").classList.add("hidden");$("pauseOnlineTable").classList.add("hidden");
    $("voiceBtn").classList.add("hidden");$("chatBtn").classList.add("hidden");
  }
  async function leaveSpectator(){
    if(spectatorChannel){await window.supabase21Game.removeChannel(spectatorChannel);spectatorChannel=null;}
    spectatorTable=null;$("leaveSpectator").classList.add("hidden");$("modal").classList.add("hidden");
    $("voiceBtn").classList.remove("hidden");$("chatBtn").classList.remove("hidden");
    ["startGameBtn","drawCardBtn","standBtn","closeBankBtn","nextPlayerBtn","nextRoundBtn"].forEach(id=>$(id).classList.remove("hidden"));
    await refreshOccupancy();
  }
  async function watchOnlineTable(i){
    const client=window.supabase21Game,user=window.current21GameUser,tableId=i+1;
    if(!client||!user){alert("برای تماشای میز ابتدا وارد حساب شوید.");return;}
    if(seatedTable){alert("ابتدا از میز فعلی خارج شوید، سپس می‌توانید تماشاگر شوید.");return;}
    if(spectatorChannel)await client.removeChannel(spectatorChannel);
    spectatorTable=tableId;
    $("modalTitle").textContent="تماشای میز "+tableId;
    $("modal").classList.remove("hidden");$("leaveSpectator").classList.remove("hidden");
    try{
      await renderSpectatorLobby(tableId);
      spectatorChannel=client.channel("spectator-table-"+tableId)
        .on("postgres_changes",{event:"*",schema:"public",table:"table_seats",filter:"table_id=eq."+tableId},()=>renderSpectatorLobby(tableId).catch(console.error))
        .on("postgres_changes",{event:"*",schema:"public",table:"table_public_state",filter:"table_id=eq."+tableId},()=>renderSpectatorLobby(tableId).catch(console.error))
        .subscribe();
    }catch(e){alert("نمایش میز انجام نشد: "+(e.message||e));await leaveSpectator();}
  }
  async function joinOnlineTable(i){
    const client=window.supabase21Game,user=window.current21GameUser;
    if(!client||!user){alert("برای ورود به میز ابتدا وارد حساب شوید.");return;}
    const stake=stakes[i];
    if(Number(user.demo_chips||0)<stake*4){alert("برای این میز حداقل "+cash(stake*4)+" ژتون لازم است. از منو درخواست شارژ ژتون بدهید.");return;}
    try{
      const {error:cleanupError}=await client.rpc("game_cleanup_stale_players");
      if(cleanupError)console.warn("stale-seat cleanup before join:",cleanupError.message);
      const {data:existing,error:existingErr}=await client.from("table_seats").select("table_id,seat_no").eq("user_id",user.id);
      if(existingErr)throw existingErr;
      if(existing?.length&&existing[0].table_id!==i+1){alert("شما هم‌اکنون روی میز دیگری نشسته‌اید. ابتدا آن میز را ترک کنید.");return;}
      if(!existing?.length){
        const {data:occupied,error}=await client.from("table_seats").select("seat_no").eq("table_id",i+1);
        if(error)throw error;if((occupied||[]).length>=tableCapacities[i]){alert("ظرفیت این میز تکمیل است.");return;}const used=new Set((occupied||[]).map(x=>x.seat_no));
        let seatNo=1;while(used.has(seatNo)&&seatNo<=6)seatNo++;
        if(seatNo>6){alert("این میز پر است. میز دیگری انتخاب کنید.");return;}
        const {error:insertErr}=await client.from("table_seats").insert({table_id:i+1,user_id:user.id,seat_no:seatNo});
        if(insertErr)throw insertErr;
      }
      clearPauseKickTimer();const resumed=await client.rpc("game_action",{p_table_id:i+1,p_action:"resume"});if(resumed.error)throw resumed.error;
      seatedTable=i+1;
      $("modalTitle").textContent="میز "+(i+1);$("modal").classList.remove("hidden");
      $("leaveOnlineTable").classList.remove("hidden");$("pauseOnlineTable").classList.remove("hidden");
      await setupTableChannels(seatedTable,i);await renderLobby(i);
    }catch(e){alert("ورود به میز انجام نشد: "+(e.message||e));}
  }
  async function sendGameAction(action){
    const client=window.supabase21Game;if(!client||!seatedTable||actionInFlight)return;
    actionInFlight=true;
    if(window.unlock21Audio)window.unlock21Audio();
    const actionButtons=["startGameBtn","drawCardBtn","drawTwoBtn","bankotBtn","standBtn","closeBankBtn","handoverBankBtn"];
    actionButtons.forEach(id=>{const el=$(id);if(el)el.disabled=true;});
    try{
      const tableAtStart=seatedTable;
      const {data,error}=await client.rpc("game_action",{p_table_id:tableAtStart,p_action:action});
      if(error)throw error;
      if(seatedTable===tableAtStart){
        if(data?.message)$("status").textContent=data.message;
        queueLobbyRender(tableAtStart-1);
      }
      if(window.refresh21GameProfile)window.refresh21GameProfile().catch(console.warn);
      if(action==="pause"){schedulePauseKick(tableAtStart);$("modal").classList.add("hidden");}
    }catch(e){alert("خطای بازی: "+(e.message||e));}
    finally{actionInFlight=false;actionButtons.forEach(id=>{const el=$(id);if(el)el.disabled=false;});}
  }
  async function leaveOnlineTable(){
    const client=window.supabase21Game,user=window.current21GameUser;if(!client||!user||!seatedTable)return;
    const tableId=seatedTable;
    if(presenceTimer)clearInterval(presenceTimer);presenceTimer=null;
    clearPauseKickTimer();
    if(voiceEnabled)clearVoiceConnections(true);
    const {error}=await client.rpc("game_leave_table",{p_table_id:tableId});
    if(error){alert("ترک میز انجام نشد: "+error.message);return;}
    for(const ch of [channel,chatChannel,voiceChannel])if(ch)await client.removeChannel(ch);
    if(autoTickTimer)clearInterval(autoTickTimer);autoTickTimer=null;
    channel=null;chatChannel=null;voiceChannel=null;voiceChannelReady=false;seatedTable=null;
    $("leaveOnlineTable").classList.add("hidden");$("pauseOnlineTable").classList.add("hidden");$("modal").classList.add("hidden");
  }
  window.addEventListener("DOMContentLoaded",()=>{
    window.joinTable=joinOnlineTable;window.watchTable=watchOnlineTable;
    $("leaveOnlineTable").addEventListener("click",leaveOnlineTable);
    $("leaveSpectator").addEventListener("click",leaveSpectator);
    $("closeModal").addEventListener("click",()=>{if(spectatorTable)leaveSpectator();});
    $("modal").addEventListener("click",e=>{if(e.target===$("modal")&&spectatorTable)leaveSpectator();});
    $("startGameBtn").addEventListener("click",()=>sendGameAction("start"));
    $("drawCardBtn").addEventListener("click",()=>sendGameAction($("drawCardBtn").dataset.action||"draw"));
    $("drawTwoBtn").addEventListener("click",()=>sendGameAction("draw_two"));
    $("bankotBtn").addEventListener("click",showBankotOptions);
    $("standBtn").addEventListener("click",()=>sendGameAction("stand"));
    $("closeBankBtn").addEventListener("click",()=>sendGameAction("close"));
    $("handoverBankBtn").addEventListener("click",()=>sendGameAction("handover"));
    $("pauseOnlineTable").textContent="خروج موقت";
    $("pauseOnlineTable").addEventListener("click",()=>sendGameAction("pause"));
    $("chatBtn").onclick=()=>{$("chatPanel").classList.toggle("hidden");if(!$("chatPanel").classList.contains("hidden")){$("chatUnreadDot").classList.add("hidden");hasUnreadChat=false;loadChat();}};
    $("stickerBtn").onclick=()=>$("stickerPicker").classList.toggle("hidden");
    $("stickerPicker").querySelectorAll("[data-sticker]").forEach(b=>b.onclick=()=>{$("chatInput").value+=b.dataset.sticker;$("chatInput").focus();});
    $("sendChat").onclick=sendChat;
    $("chatInput").addEventListener("keydown",e=>{if(e.key==="Enter"){e.preventDefault();sendChat();}});
    $("voiceBtn").onclick=toggleVoice;
    document.addEventListener("pointerdown",()=>{for(const audio of audioEls.values())if(audio.srcObject)audio.play().catch(()=>{});},{passive:true});
    window.addEventListener("21game:authenticated",refreshOccupancy);
    const client=window.supabase21Game;
    if(client){refreshOccupancy();setInterval(()=>{if(window.current21GameUser)refreshOccupancy();},15000);client.channel("lobby-occupancy").on("postgres_changes",{event:"*",schema:"public",table:"table_seats"},refreshOccupancy).subscribe();}
    $("closeModal").addEventListener("click",()=>{if(seatedTable)$("modal").classList.add("hidden");});
  });
})();