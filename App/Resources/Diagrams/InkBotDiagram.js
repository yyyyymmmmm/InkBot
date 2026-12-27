// Trusted host code only. Source is passed as structured data to the renderer.
(() => {
    "use strict";
    let serial = 0;
    const notSafe = /%%\s*\{|^\s*---\s*$|^\s*(?:click|links?|callback)\s|(?:javascript|data|file|https?):\s*\/\/|<\s*\/?(?:foreignObject|script|img|iframe|svg|style)\b/im;

    async function mermaidSVG(source, dark) {
        if (notSafe.test(source) || source.length > 24000) throw new Error("Unsupported settings");
        const api = globalThis.mermaid;
        api.initialize({
            startOnLoad: false, securityLevel: "strict", suppressErrorRendering: true,
            maxTextSize: 24000, maxEdges: 400, htmlLabels: false, flowchart: { htmlLabels: false },
            theme: dark ? "dark" : "default", fontFamily: "-apple-system, sans-serif",
            gantt: { useMaxWidth: false, axisFormat: "%m/%d", topPadding: 46, barHeight: 26, fontSize: 14, sectionFontSize: 14 }, sequence: { wrap: true, width: 138 }
        });
        const {svg} = await api.render("inkbot" + (++serial), source);
        return svg;
    }

    async function raster(svg, dark) {
        if (typeof svg !== "string" || svg.length > 4000000) throw new Error("Large output");
        const doc = new DOMParser().parseFromString(svg, "image/svg+xml");
        const root = doc.documentElement;
        if (root.localName !== "svg" || root.querySelector("foreignObject,script,iframe,object,image,animate,set")) {
            throw new Error("Unsupported SVG");
        }
        // The default saturated yellow branches and alternating text colours are
        // hard to read at thumbnail size. Keep the hierarchy clear in both themes.
        if (root.classList.contains("mindmapDiagram")) {
            const colors = dark ? ["#253e61","#173f40","#3a315c","#533641","#464128"] :
                ["#e3efff","#def5ee","#f0eaff","#ffeaef","#fff1d4"];
            const edges = dark ? ["#73a8fc","#55c7ad","#a998fb","#f18ca9","#edbd5d"] :
                ["#729ee0","#44ab95","#9e87dc","#d9849b","#dfad57"];
            const group = (node, pattern) => Number(pattern.exec(node.getAttribute("class"))?.[1] || 0) % colors.length;
            for (const node of root.querySelectorAll(".mindmap-node")) {
                const branch = group(node, /section-(\d+)/);
                const main = node.classList.contains("section-root");
                for (const shape of node.querySelectorAll("rect, circle, polygon, path")) {
                    shape.style.setProperty("fill", main ? "#365fd9" : colors[branch], "important");
                    shape.style.setProperty("stroke", "none", "important");
                }
                for (const label of node.querySelectorAll("text, tspan")) {
                    label.style.setProperty("fill", main || dark ? "#fff" : "#172439", "important");
                }
                for (const line of node.querySelectorAll("line")) line.style.setProperty("stroke", edges[branch], "important");
            }
            for (const path of root.querySelectorAll(".edge")) {
                path.style.setProperty("stroke", edges[group(path, /section-edge-(\d+)/)], "important");
                path.style.setProperty("stroke-width", "2.5px", "important");
            }
        }
        // Mermaid can emit several hourly ticks with identical calendar labels on
        // short schedules. Retain the first tick per date when using the day axis.
        if (root.classList.contains("gantt") || root.getAttribute("aria-roledescription") === "gantt") {
            let previous = "";
            for (const tick of root.querySelectorAll(".tick")) {
                const label = tick.querySelector("text")?.textContent;
                if (!label) continue;
                if (label === previous) tick.remove();
                previous = label;
            }
        }
        const rect = root.viewBox.baseVal;
        let w = rect.width || parseFloat(root.getAttribute("width"));
        let h = rect.height || parseFloat(root.getAttribute("height"));
        if (![w, h].every(n => Number.isFinite(n) && n > 0 && n < 100000)) throw new Error("Invalid size");
        if (!rect.width) root.setAttribute("viewBox", "0 0 " + w + " " + h);
        const scale = Math.min(3, 4096 / w, 4096 / h, Math.sqrt(4000000 / (w * h)));
        w = Math.ceil(w * scale);
        h = Math.ceil(h * scale);
        root.removeAttribute("style");
        root.setAttribute("width", w);
        root.setAttribute("height", h);
        const image = new Image();
        const text = new XMLSerializer().serializeToString(root);
        image.src = "data:image/svg+xml;charset=utf-8," + encodeURIComponent(text);
        await image.decode();
        const canvas = document.createElement("canvas");
        canvas.width = w;
        canvas.height = h;
        const ctx = canvas.getContext("2d");
        ctx.fillStyle = dark ? "#1c1c1e" : "#ffffff";
        ctx.fillRect(0, 0, w, h);
        ctx.drawImage(image, 0, 0);
        const png = canvas.toDataURL("image/png").split(",")[1];
        canvas.width = canvas.height = 1;
        return png;
    }

    globalThis.inkBotDiagram = async function(source, chart, dark) {
        try {
            const result = chart ? globalThis.inkBotChart(source, dark, 430) :
                {svg: await mermaidSVG(source, dark), rows: [], title: ""};
            return {png: await raster(result.svg, dark), title: result.title, rows: result.rows};
        } finally {
            document.body.replaceChildren();
        }
    };
})();
