/* Visual effects: glitch, scan slice and "decrypt" text on hover. The FX button turns them off. */
(function () {
  "use strict";
  var root = document.documentElement;
  var GL = "ABCDEF0123456789#%&<>/\\|=+*";

  function off() { return root.classList.contains("fx-off"); }
  function rand(a, b) { return a + Math.random() * (b - a); }

  try { if (localStorage.getItem("agc-fx") === "off") root.classList.add("fx-off"); } catch (e) {}
  document.getElementById("fx-toggle").addEventListener("click", function () {
    root.classList.toggle("fx-off");
    try { localStorage.setItem("agc-fx", off() ? "off" : "on"); } catch (e) {}
  });

  try { if (localStorage.getItem("agc-scan") === "off") root.classList.add("scan-off"); } catch (e) {}
  document.getElementById("scan-toggle").addEventListener("click", function () {
    var disabled = root.classList.toggle("scan-off");
    try { localStorage.setItem("agc-scan", disabled ? "off" : "on"); } catch (e) {}
  });

  var slice = document.getElementById("fx-slice");
  (function sliceLoop() {
    setTimeout(function () {
      if (!off()) {
        slice.style.top = rand(10, 90) + "%";
        slice.classList.remove("go");
        void slice.offsetWidth;
        slice.classList.add("go");
      }
      sliceLoop();
    }, rand(6000, 14000));
  })();

  (function glitchLoop() {
    setTimeout(function () {
      var el = Array.prototype.filter.call(document.querySelectorAll(".glitch"), function (n) { return n.offsetParent; }).pop();
      if (el && !off()) {
        el.classList.add("gl-now");
        setTimeout(function () { el.classList.remove("gl-now"); }, 450);
      }
      glitchLoop();
    }, rand(4000, 9000));
  })();

  function scramble(el) {
    if (el._scr || el.children.length || off()) return;
    var fin = el.textContent;
    var chars = Array.from(fin); // keeps emojis whole
    if (!fin || chars.length > 28) return;
    el._scr = true;
    var last = fin, start = performance.now();
    (function frame() {
      // the app changed the text meanwhile: leave it alone
      if (el.textContent !== last) { el._scr = false; return; }
      var k = Math.min(1, (performance.now() - start) / 380);
      last = k >= 1 ? fin : chars.map(function (ch, i) {
        return (ch.charCodeAt(0) > 126 || ch === " " || i < chars.length * k) ? ch : GL[Math.random() * GL.length | 0];
      }).join("");
      el.textContent = last;
      if (k < 1) requestAnimationFrame(frame); else el._scr = false;
    })();
  }

  document.addEventListener("mouseover", function (ev) {
    var t = ev.target.closest && ev.target.closest(".btn, .navtab");
    if (t && !t.contains(ev.relatedTarget)) scramble(t);
  });
})();
