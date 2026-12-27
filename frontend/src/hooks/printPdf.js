/* ============================================================================
 * iPhone / iPad printing.
 *
 * Safari on iOS ignores `@page { margin: 0 }`: it always adds its own margins
 * and stamps the page URL and the date under the document, which a web page
 * cannot turn off. A document can therefore be turned into a real one-page A4
 * PDF here; printed from the iOS share sheet, a PDF gets nothing added to it.
 * ========================================================================== */

// iPadOS introduces itself as a Mac, but a Mac has no touch screen.
export const isIOS = () =>
  /iP(hone|ad|od)/.test(navigator.userAgent) ||
  (/Mac/.test(navigator.platform) && navigator.maxTouchPoints > 1);

const PAGE_W = 210;
const PAGE_H = 297;
const MARGIN = 10;

function roundedPath(ctx, x, y, w, h, r) {
  const q = Math.max(0, Math.min(r, w / 2, h / 2));
  ctx.beginPath();
  ctx.moveTo(x + q, y);
  ctx.arcTo(x + w, y, x + w, y + h, q);
  ctx.arcTo(x + w, y + h, x, y + h, q);
  ctx.arcTo(x, y + h, x, y, q);
  ctx.arcTo(x, y, x + w, y, q);
  ctx.closePath();
}

// Draw a laid-out sheet on a canvas, at the exact positions the browser gave it.
// The text goes through the browser's own text engine, so Arabic letters join
// and the web font is kept. Covers what the display sheets use: backgrounds,
// solid borders (uniform, or a bottom rule), rounded corners, single-line texts
// (also squeezed with scaleX) and inline SVG paths. NOT images or wrapped text.
function drawSheet(sheet, scale) {
  const origin = sheet.getBoundingClientRect();
  const canvas = document.createElement("canvas");
  canvas.width = Math.round(origin.width * scale);
  canvas.height = Math.round(origin.height * scale);
  const ctx = canvas.getContext("2d");
  ctx.scale(scale, scale);
  ctx.fillStyle = "#fff";
  ctx.fillRect(0, 0, origin.width, origin.height);

  const drawBox = (el, cs) => {
    const r = el.getBoundingClientRect();
    const x = r.left - origin.left;
    const y = r.top - origin.top;
    const radius = parseFloat(cs.borderTopLeftRadius) || 0;
    if (!/^(transparent|rgba\(.*, 0\))$/.test(cs.backgroundColor)) {
      ctx.fillStyle = cs.backgroundColor;
      roundedPath(ctx, x, y, r.width, r.height, radius);
      ctx.fill();
    }
    const top = cs.borderTopStyle === "none" ? 0 : parseFloat(cs.borderTopWidth) || 0;
    const bottom = cs.borderBottomStyle === "none" ? 0 : parseFloat(cs.borderBottomWidth) || 0;
    if (top) {
      ctx.strokeStyle = cs.borderTopColor;
      ctx.lineWidth = top;
      roundedPath(ctx, x + top / 2, y + top / 2, r.width - top, r.height - top, radius - top / 2);
      ctx.stroke();
    } else if (bottom) {
      ctx.fillStyle = cs.borderBottomColor;
      ctx.fillRect(x, y + r.height - bottom, r.width, bottom);
    }
  };

  const drawText = (node, cs) => {
    const range = document.createRange();
    range.selectNodeContents(node);
    const r = range.getBoundingClientRect();
    if (!r.width) return;
    const text = node.nodeValue;
    ctx.font = `${cs.fontStyle} ${cs.fontWeight} ${cs.fontSize} ${cs.fontFamily}`;
    ctx.fillStyle = cs.color;
    ctx.textAlign = "left";
    ctx.textBaseline = "alphabetic";
    ctx.direction = cs.direction;
    const m = ctx.measureText(text);
    // The box of a line of text spans exactly the ascent + descent of its font.
    const ascent = m.fontBoundingBoxAscent;
    const box = ascent + m.fontBoundingBoxDescent;
    const baseline = r.top - origin.top + (r.height - box) / 2 + ascent;
    const spacing = parseFloat(cs.letterSpacing) || 0;
    ctx.save();
    ctx.translate(r.left - origin.left, baseline);
    // Letter by letter only for visibly spaced-out Latin text: Arabic must stay
    // whole to join, and the app's slight global spacing is absorbed by the width.
    if (spacing > 0.1 * parseFloat(cs.fontSize) && !/[\u0600-\u06FF]/.test(text)) {
      let x = 0;
      for (const ch of text) {
        ctx.fillText(ch, x, 0);
        x += ctx.measureText(ch).width + spacing;
      }
    } else {
      ctx.scale(r.width / m.width, 1);
      ctx.fillText(text, 0, 0);
    }
    ctx.restore();
  };

  const drawSvg = (svg) => {
    const r = svg.getBoundingClientRect();
    const vb = svg.viewBox.baseVal;
    const k = Math.min(r.width / vb.width, r.height / vb.height);
    ctx.save();
    ctx.translate(
      r.left - origin.left + (r.width - vb.width * k) / 2,
      r.top - origin.top + (r.height - vb.height * k) / 2
    );
    ctx.scale(k, k);
    ctx.translate(-vb.x, -vb.y);
    svg.querySelectorAll("path").forEach((path) => {
      ctx.fillStyle = getComputedStyle(path).fill;
      ctx.fill(new Path2D(path.getAttribute("d")));
    });
    ctx.restore();
  };

  const walk = (el) => {
    if (el.tagName.toLowerCase() === "svg") { drawSvg(el); return; }
    const cs = getComputedStyle(el);
    drawBox(el, cs);
    el.childNodes.forEach((n) => {
      if (n.nodeType === 1) walk(n);
      else if (n.nodeType === 3 && n.nodeValue.trim()) drawText(n, cs);
    });
  };
  walk(sheet);
  return canvas;
}

// Turn a laid-out sheet into a single-page A4 PDF file.
export async function sheetToPdf(sheet, filename) {
  // Only downloaded when an iPhone actually prints.
  const { jsPDF } = await import("jspdf");
  await document.fonts?.ready;
  const canvas = drawSheet(sheet, 3);

  const fit = Math.min((PAGE_W - 2 * MARGIN) / canvas.width, (PAGE_H - 2 * MARGIN) / canvas.height);
  const w = canvas.width * fit;
  const h = canvas.height * fit;
  const pdf = new jsPDF({ unit: "mm", format: "a4", orientation: "portrait" });
  pdf.addImage(canvas.toDataURL("image/jpeg", 0.95), "JPEG", (PAGE_W - w) / 2, (PAGE_H - h) / 2, w, h);
  return new File([pdf.output("blob")], filename, { type: "application/pdf" });
}

// iOS opens the share sheet only straight from a tap, and making the PDF takes
// a moment: show a small dialog whose button is that tap.
export function openPdfDialog(filePromise, { onError } = {}) {
  const overlay = document.createElement("div");
  overlay.className = "no-print";
  overlay.style.cssText =
    "position:fixed;inset:0;z-index:100;display:flex;align-items:center;justify-content:center;padding:16px;background:rgba(0,0,0,.75);";
  overlay.innerHTML = `
    <div role="dialog" aria-modal="true" class="glass-panel" style="width:100%;max-width:340px;padding:24px;text-align:center">
      <p class="heading text-base text-text-primary" data-msg>Préparation du PDF… · جاري التحضير</p>
      <p class="text-xs text-text-muted" style="margin:8px 0 18px" data-hint></p>
      <button type="button" class="btn-primary" style="width:100%;justify-content:center" data-print disabled>Imprimer · طباعة</button>
      <button type="button" class="btn-ghost" style="width:100%;justify-content:center;margin-top:10px" data-close>Fermer · إغلاق</button>
    </div>`;
  document.body.appendChild(overlay);
  const $ = (name) => overlay.querySelector(`[data-${name}]`);

  let url = null;
  let closed = false;
  const close = () => {
    closed = true;
    overlay.remove();
    // leave a tab that was just opened on the PDF the time to load it
    if (url) setTimeout(() => URL.revokeObjectURL(url), 60000);
  };
  $("close").onclick = close;

  filePromise.then(
    (file) => {
      if (closed) return;
      const canShare = !!navigator.canShare?.({ files: [file] });
      $("msg").textContent = "Document prêt · المستند جاهز";
      $("hint").textContent = canShare
        ? "Appuyez sur Imprimer, puis choisissez «\u00a0Imprimer\u00a0» dans la liste."
        : "Le PDF s'ouvre dans un nouvel onglet : Partager → Imprimer.";
      $("print").disabled = false;
      $("print").onclick = async () => {
        if (canShare) {
          try {
            await navigator.share({ files: [file] });
            close();
            return;
          } catch (e) {
            if (e?.name === "AbortError") return; // list closed: the dialog stays for another try
          }
        }
        url = url || URL.createObjectURL(file);
        if (!window.open(url, "_blank")) window.location.href = url;
      };
    },
    (e) => {
      console.error("PDF generation failed", e);
      if (closed) return;
      close();
      onError?.();
    }
  );
}
