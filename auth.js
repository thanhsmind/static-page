/* ════════════════════════════════════════════════════════════════════════
   auth.js — Anphabe Tools shared authentication gate
   ────────────────────────────────────────────────────────────────────────
   Nhúng file này (sau Supabase SDK) trong mọi trang cần login:

     <script src="https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/dist/umd/supabase.js"></script>
     <script src="auth.js"></script>

   ─ Hành vi ─
   • Tự check session khi DOM ready.
   • Nếu chưa login → hiện overlay full màn hình, nút "Đăng nhập Microsoft".
   • Sau khi login thành công → tự ẩn overlay, emit event `anphabe-auth-ready`.
   • Chỉ cho phép email kết thúc bằng @anphabe.com.

   ─ API ─ (sau khi auth ready)
     window.AnphabeAuth.client   // Supabase client (dùng cho query)
     window.AnphabeAuth.user     // user object
     window.AnphabeAuth.email    // email
     window.AnphabeAuth.signOut()
     window.AnphabeAuth.ready    // Promise resolve khi đã login

   ─ Setup Supabase (1 lần) ─
   1) Auth → Providers → bật Azure → nhập Azure AD client_id/secret
   2) Authentication → URL Configuration → Redirect URLs:
        thêm domain host file này (vd: https://tools.anphabe.com/)
   3) Azure AD app → Redirect URIs:
        https://<project>.supabase.co/auth/v1/callback
   ════════════════════════════════════════════════════════════════════════ */

(function(){
  const SUPABASE_URL      = '__SUPABASE_URL__';       // vd: https://abcxyz.supabase.co
  const SUPABASE_ANON_KEY = '__SUPABASE_ANON_KEY__';  // anon/public key
  const ALLOWED_DOMAIN    = 'anphabe.com';

  const CONFIGURED = !SUPABASE_URL.includes('__') && !SUPABASE_ANON_KEY.includes('__');

  // ─ Theme default (match 3 pages) ──────────────────────────────────────
  if (!document.documentElement.dataset.theme) {
    try {
      const saved = localStorage.getItem('dashboard-theme');
      document.documentElement.dataset.theme = saved || 'light';
    } catch (e) { document.documentElement.dataset.theme = 'light'; }
  }

  // ─ Inject styles ──────────────────────────────────────────────────────
  const style = document.createElement('style');
  style.textContent = `
  #aa-overlay{--aa-bg:#080c14;--aa-surface:#0f1724;--aa-border:#1c2b3f;--aa-text:#e2e8f0;--aa-text3:#5e7389;--aa-shadow:rgba(0,0,0,.5);--aa-err:#fca5a5}
  :root[data-theme="light"] #aa-overlay{--aa-bg:#f1f5f9;--aa-surface:#ffffff;--aa-border:#e2e8f0;--aa-text:#0f172a;--aa-text3:#64748b;--aa-shadow:rgba(15,23,42,.15);--aa-err:#b91c1c}
  #aa-overlay{position:fixed;inset:0;background:var(--aa-bg);display:flex;align-items:center;justify-content:center;z-index:99999;font-family:'Be Vietnam Pro',sans-serif;padding:20px;color:var(--aa-text);animation:aa-fd .25s ease}
  #aa-overlay .aa-card{max-width:420px;width:100%;padding:44px 36px;background:var(--aa-surface);border:1px solid var(--aa-border);border-radius:16px;text-align:center;box-shadow:0 20px 60px var(--aa-shadow);animation:aa-cd .35s cubic-bezier(.4,0,.2,1)}
  #aa-overlay .aa-ico{font-size:52px;margin-bottom:16px}
  #aa-overlay h2{font-size:22px;margin-bottom:8px;font-weight:800;letter-spacing:-.5px;background:linear-gradient(135deg,#60a5fa,#0a66c2);-webkit-background-clip:text;background-clip:text;-webkit-text-fill-color:transparent}
  #aa-overlay .aa-p{color:var(--aa-text3);font-size:13px;margin-bottom:24px;line-height:1.6}
  #aa-overlay .aa-p b{color:var(--aa-text);font-weight:700}
  #aa-overlay .aa-p code{padding:1px 7px;background:var(--aa-border);border-radius:5px;font-size:11.5px;font-family:'Courier New',monospace}
  #aa-overlay .aa-err{background:rgba(239,68,68,.1);border:1px solid rgba(239,68,68,.3);color:var(--aa-err);padding:10px 14px;border-radius:8px;font-size:12.5px;margin-bottom:16px;text-align:left;line-height:1.5}
  #aa-overlay .aa-btn{width:100%;padding:14px;background:#fff;color:#1e293b;border:none;border-radius:8px;font-family:inherit;font-size:14px;font-weight:600;cursor:pointer;display:flex;align-items:center;justify-content:center;gap:12px;transition:transform .15s,box-shadow .15s;box-shadow:0 2px 8px rgba(0,0,0,.15)}
  #aa-overlay .aa-btn:hover:not(:disabled){transform:translateY(-1px);box-shadow:0 6px 20px rgba(0,0,0,.2)}
  #aa-overlay .aa-btn:disabled{opacity:.6;cursor:wait}
  #aa-overlay .aa-logo{width:18px;height:18px;display:inline-grid;grid-template:repeat(2,1fr)/repeat(2,1fr);gap:2px;flex-shrink:0}
  #aa-overlay .aa-logo span:nth-child(1){background:#f25022}
  #aa-overlay .aa-logo span:nth-child(2){background:#7fba00}
  #aa-overlay .aa-logo span:nth-child(3){background:#00a4ef}
  #aa-overlay .aa-logo span:nth-child(4){background:#ffb900}
  #aa-overlay .aa-foot{margin-top:20px;font-size:11px;color:var(--aa-text3);letter-spacing:.3px}
  @keyframes aa-fd{from{opacity:0}to{opacity:1}}
  @keyframes aa-cd{from{opacity:0;transform:translateY(-14px) scale(.97)}to{opacity:1;transform:translateY(0) scale(1)}}
  `;
  document.head.appendChild(style);

  // ─ SDK check ──────────────────────────────────────────────────────────
  if (!window.supabase) {
    console.error('[auth.js] Supabase JS SDK chưa được load. Thêm <script src="https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2"></script> TRƯỚC auth.js');
    return;
  }

  const sb = CONFIGURED
    ? window.supabase.createClient(SUPABASE_URL, SUPABASE_ANON_KEY)
    : null;

  let readyResolve;
  const readyPromise = new Promise(r => { readyResolve = r; });

  window.AnphabeAuth = {
    client: sb,
    user: null,
    email: null,
    session: null,
    ready: readyPromise,
    signOut: async function(){
      if (sb) await sb.auth.signOut();
      location.reload();
    },
    getSession: async function(){
      return sb ? (await sb.auth.getSession()).data.session : null;
    }
  };

  // ─ Overlay UI ─────────────────────────────────────────────────────────
  function showOverlay(errMsg){
    let ov = document.getElementById('aa-overlay');
    if (ov) {
      const er = ov.querySelector('.aa-err');
      if (er) { er.textContent = errMsg || ''; er.style.display = errMsg ? '' : 'none'; }
      return;
    }
    ov = document.createElement('div');
    ov.id = 'aa-overlay';
    const body = CONFIGURED
      ? `Đăng nhập bằng tài khoản Microsoft <b>@${ALLOWED_DOMAIN}</b> của bạn để tiếp tục.`
      : `⚠️ Chưa cấu hình Supabase trong <code>auth.js</code>. Điền <code>SUPABASE_URL</code> và <code>SUPABASE_ANON_KEY</code>.`;
    ov.innerHTML = `
      <div class="aa-card">
        <div class="aa-ico">🔐</div>
        <h2>Anphabe Tools</h2>
        <div class="aa-p">${body}</div>
        <div class="aa-err" style="display:${errMsg ? '' : 'none'}">${errMsg || ''}</div>
        ${CONFIGURED ? `
        <button class="aa-btn" id="aa-signin">
          <span class="aa-logo"><span></span><span></span><span></span><span></span></span>
          <span class="aa-lbl">Đăng nhập với Microsoft</span>
        </button>
        <div class="aa-foot">🔒 SSO qua Azure AD · Session bảo mật bằng Supabase</div>
        ` : `<div class="aa-foot">Xem hướng dẫn ở đầu file auth.js</div>`}
      </div>`;
    document.body.appendChild(ov);
    const btn = document.getElementById('aa-signin');
    if (btn) btn.onclick = signIn;
  }

  function hideOverlay(){
    const ov = document.getElementById('aa-overlay');
    if (ov) ov.remove();
  }

  async function signIn(){
    const btn = document.getElementById('aa-signin');
    const lbl = btn && btn.querySelector('.aa-lbl');
    if (btn) btn.disabled = true;
    if (lbl) lbl.textContent = 'Đang chuyển hướng…';
    try {
      const { error } = await sb.auth.signInWithOAuth({
        provider: 'azure',
        options: {
          scopes: 'email openid profile',
          redirectTo: window.location.href.split('#')[0].split('?')[0]
        }
      });
      if (error) throw error;
    } catch (e) {
      if (btn) btn.disabled = false;
      if (lbl) lbl.textContent = 'Đăng nhập với Microsoft';
      showOverlay('Lỗi: ' + (e.message || e));
    }
  }

  // ─ Session check ──────────────────────────────────────────────────────
  async function check(){
    if (!CONFIGURED) { showOverlay(); return; }

    try {
      const { data: { session } } = await sb.auth.getSession();
      if (!session) { showOverlay(); return; }

      const email = (session.user.email || '').toLowerCase();
      if (!email.endsWith('@' + ALLOWED_DOMAIN)) {
        await sb.auth.signOut();
        showOverlay(`⚠️ Chỉ tài khoản @${ALLOWED_DOMAIN} được truy cập. Bạn đang đăng nhập: ${email}`);
        return;
      }

      window.AnphabeAuth.user    = session.user;
      window.AnphabeAuth.email   = email;
      window.AnphabeAuth.session = session;
      hideOverlay();
      readyResolve({ session, email, user: session.user });
      window.dispatchEvent(new CustomEvent('anphabe-auth-ready', { detail: { session, email } }));
    } catch (e) {
      console.error('[auth.js] check failed:', e);
      showOverlay('Lỗi kết nối Supabase: ' + (e.message || e));
    }
  }

  if (sb) {
    sb.auth.onAuthStateChange(function(event){
      if (event === 'SIGNED_IN')  check();
      if (event === 'SIGNED_OUT') { showOverlay(); location.reload(); }
    });
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', check);
  } else {
    check();
  }
})();
