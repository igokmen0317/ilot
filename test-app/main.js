// Fausse app Claude : une page avec un bouton « Arrêter la réponse » qui apparaît et disparaît.
const { app, BrowserWindow } = require("electron");
const http = require("http");
const wait = (s) => new Promise((r) => setTimeout(r, s * 1000));
const page = `<title>Recette de crêpes - Claude</title><nav>${"<button>Une conversation</button>".repeat(300)}
<button>Stop response times at work</button></nav><main>${"<p>Un <b>long</b> message.</p>".repeat(1500)}</main><div id=z></div>`;
app.whenReady().then(() => {
  const server = http.createServer((q, r) => { r.setHeader("content-type", "text/html; charset=utf-8"); r.end(page); });
  server.listen(0, "127.0.0.1", async () => {
    const w = new BrowserWindow({ width: 700, height: 400, y: 300 });
    await w.loadURL(`http://127.0.0.1:${server.address().port}/new`);
    const js = (code) => w.webContents.executeJavaScript(code + ";0");
    const on = `z.innerHTML='<button aria-label="Arrêter la réponse">x</button>'`;
    // Comme la vraie app, la réponse s'écrit peu à peu tant que le bouton est là.
    await js(`setInterval(()=>{if(z.innerHTML)document.querySelector("main").append(" mot")},200)`);
    await wait(5); console.log("page: début"); await js(on);
    await wait(2); await js(`history.pushState(0,"","/chat/a")`);
    await wait(4); console.log("page: fin"); await js(`z.innerHTML=""`);
    await wait(6); console.log("page: début"); await js(on);
    await wait(5); console.log("page: autre conversation"); await js(`z.innerHTML="";history.pushState(0,"","/chat/b")`);
    await wait(5); console.log("page: demande");
    await js(`z.innerHTML='<div><p>Claude veut utiliser <b>Créer un événement</b> de Calendrier</p><div><button>Refuser</button><button>Toujours autoriser</button><button id=ok>Autoriser une fois ⏎</button></div></div>';
      ok.onclick=()=>{z.innerHTML="";document.title="AUTORISÉ"}`);
    for (let i = 0; i < 24 && w.getTitle() !== "AUTORISÉ"; i++) await wait(0.5);
    console.log("page: " + w.getTitle());
    await wait(3); app.quit();
  });
});
