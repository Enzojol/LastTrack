/* Draws the seven-segment times and fills the level bars for banner.html and social.html.
   Static: nothing animates, the page is only ever screenshotted. */
(function () {
  var NS = "http://www.w3.org/2000/svg";
  function H(x, y, l) { return [x, y, x + 1, y - 1, x + l - 1, y - 1, x + l, y, x + l - 1, y + 1, x + 1, y + 1].join(" "); }
  function V(x, y, l) { return [x, y, x + 1, y + 1, x + 1, y + l - 1, x, y + l, x - 1, y + l - 1, x - 1, y + 1].join(" "); }
  var SEG = { a: H(1.2, 1, 5.6), g: H(1.2, 7, 5.6), d: H(1.2, 13, 5.6), f: V(1, 1.6, 4.8), b: V(7, 1.6, 4.8), e: V(1, 7.6, 4.8), c: V(7, 7.6, 4.8) };
  var MAP = { "0": "abcdef", "1": "bc", "2": "abdeg", "3": "abcdg", "4": "bcfg", "5": "acdfg", "6": "acdefg", "7": "abc", "8": "abcdefg", "9": "abcdfg" };

  function digit(ch) {
    var svg = document.createElementNS(NS, "svg");
    svg.setAttribute("viewBox", "-1 -.5 10 15");
    Object.keys(SEG).forEach(function (k) {
      var p = document.createElementNS(NS, "polygon");
      p.setAttribute("points", SEG[k]);
      p.setAttribute("class", "s" + (MAP[ch].indexOf(k) > -1 ? " on" : ""));
      svg.appendChild(p);
    });
    return svg;
  }

  /* data-t="1 h 04": runs of digits become lit digits, words become dot-matrix units. */
  document.querySelectorAll(".tm[data-t]").forEach(function (el) {
    var tokens = el.dataset.t.match(/\d+|[a-z]+/gi) || [];
    tokens.forEach(function (t) {
      if (/\d/.test(t[0])) {
        var g = document.createElement("span");
        g.className = "sev";
        t.split("").forEach(function (c) { g.appendChild(digit(c)); });
        el.appendChild(g);
      } else {
        var u = document.createElement("span");
        u.className = "u";
        u.textContent = t;
        el.appendChild(u);
      }
    });
  });

  /* data-bars="5,8,6,3": one column per height, in dot rows. */
  document.querySelectorAll(".eq[data-bars]").forEach(function (el) {
    el.dataset.bars.split(",").forEach(function (h) {
      var c = document.createElement("i");
      c.style.setProperty("--h", h);
      el.appendChild(c);
    });
  });
})();
