package dev.luma.youtubetv;

import java.nio.charset.StandardCharsets;

/** All resources are inline. The ticket comes from the QR fragment only, never from an HTTP GET. */
final class PhonePage {
    static byte[] render(String provider, String nonce) {
        String name = provider.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;");
        String body = "<!doctype html><html lang=zh-CN><meta charset=utf-8>"
                + "<meta name=viewport content='width=device-width, initial-scale=1, viewport-fit=cover'>"
                + "<title>Verba TV · 输入密钥</title><style nonce='" + nonce + "'>"
                + "*{box-sizing:border-box}body{margin:0;background:radial-gradient(ellipse at 90% 0,#123d45,transparent 49%),#09111c;"
                + "color:#f1f8fb;min-height:100vh;font:16px/1.65 system-ui,sans-serif}main{max-width:490px;margin:auto;padding:9vh 25px 48px}"
                + "header{display:flex;align-items:center;gap:10px;font-weight:650;letter-spacing:.4px}b{color:#6befd4}"
                + "h1{margin:50px 0 10px;font-size:29px;line-height:1.35}p{color:#adc2d0;font-size:15px;margin:10px 0 26px}"
                + "label{display:block;font-weight:600}input,button{width:100%;padding:16px;border-radius:15px;"
                + "font:inherit;color:inherit;background:#122235;border:1px solid #36516a;margin:10px 0 6px;outline-color:#69eed1}"
                + "button{background:#74ead0;color:#072523;font-weight:700;border:0}button:disabled{opacity:.65}"
                + "#status{color:#ffd69e;font-size:15px}small{display:block;font-size:13px;color:#96adbe;margin-top:22px}"
                + "</style><main><header><svg width='30' height='28' viewBox='0 0 32 28' aria-hidden='true'>"
                + "<path fill='#66ebd4' d='M0 2h9l7 13 7-13h9L18 27h-4Z'/></svg> Verba TV</header>"
                + "<h1>" + name + "</h1><p id=info>密钥先发送到这台电视，电视会直接向所选服务商验证并获取可用模型。</p>"
                + "<section id=entry><label for=key>API 密钥</label><input id=key type=password maxlength=4096 autocomplete=off"
                + " autocorrect=off autocapitalize=none spellcheck=false placeholder='在这里粘贴密钥'>"
                + "<button id=send type=button disabled>发送到电视并验证</button></section>"
                + "<div id=status role=status aria-live=polite></div>"
                + "<small>仅在可信的家庭网络中使用。确认地址与电视一致。如无法核对证书，请在电视上手动输入。</small></main>"
                + "<script nonce='" + nonce + "'>"
                + "const ticket=location.hash.slice(1),el=id=>document.getElementById(id),input=el('key'),btn=el('send');"
                + "history.replaceState(null,'','/');const say=t=>el('status').textContent=t;"
                + "const end=t=>{input.value='';el('entry').hidden=true;el('info').textContent=t;say('')};"
                + "if(!/^[a-f0-9]{48}$/.test(ticket))end('请重新扫描电视上的二维码。');else btn.disabled=false;"
                + "const timer=setTimeout(()=>end('会话已到期，请在电视上重新扫码。'),180000);"
                + "window.addEventListener('pagehide',()=>{input.value=''});"
                + "input.onkeydown=e=>{if(e.key==='Enter')btn.click()};btn.onclick=async()=>{"
                + "const value=input.value.trim();if(!/^[!-~]{1,4096}$/.test(value)){say('请输入不含空格的有效密钥。');return}"
                + "btn.disabled=true;input.value='';say('正在由电视验证…');"
                + "try{const r=await fetch('/submit',{method:'POST',redirect:'error',credentials:'omit',cache:'no-store',"
                + "headers:{'X-Verba-Pair':ticket,'Content-Type':'text/plain;charset=UTF-8'},body:value});"
                + "if(r.ok){clearTimeout(timer);el('status').textContent='';document.querySelector('h1').textContent='验证通过';"
                + "end('请在电视上选择模型，然后点击「保存并返回」。现在可关闭此页面。');return}"
                + "if([403,409,410,429].includes(r.status)){clearTimeout(timer);end(r.status===409?'本次扫码已提交，请查看电视。':'会话不可用，请在电视上重新扫码。');return}"
                + "say(r.status===422?'验证失败，请检查密钥、服务地区和权限。':'暂时无法获取模型，请检查网络后重试。');"
                + "}catch(e){say('连接已关闭或会话过期。请查看电视，必要时重新扫码。')}btn.disabled=false};"
                + "</script></html>";
        return body.getBytes(StandardCharsets.UTF_8);
    }
    private PhonePage() {}
}
