// The caller supplies the bundled ECharts library and displays the returned strings as text.
// The chart fence is data only. Never accept JS, ECharts options or HTML from the model.
(() => {
    'use strict';

    const DAY = 86400000;
    const names = new Map([
        ['line', ['Line', '折线图']], ['area', ['Area', '面积图']], ['bar', ['Bar', '条形图']],
        ['pie', ['Pie', '饼图']], ['funnel', ['Funnel', '漏斗图']], ['radar', ['Radar', '雷达图']],
        ['scatter', ['Scatter', '散点图']], ['heatmap', ['Heatmap', '热力图']],
        ['gauge', ['Gauge', '仪表图']], ['sankey', ['Sankey', '桑基图']],
        ['candlestick', ['Candlestick', 'K 线图']], ['gantt', ['Gantt', '甘特图']]
    ]);
    const isChinese = () => /^zh/i.test(window.navigator?.language || '');
    const check = condition => {
        if (!condition) throw new Error('Unsupported or invalid chart data');
    };

    // Quoted commas and escaped quotes are supported. Each physical line must be one row.
    function csv(line) {
        const row = [];
        let index = 0;
        do {
            check(row.length < 9);
            while (line[index] === ' ' || line[index] === '\t') index++;
            let cell = '';
            if (line[index] === '"') {
                index++;
                while (index < line.length) {
                    if (line[index] === '"') {
                        if (line[index + 1] !== '"') break;
                        index++;
                    }
                    cell += line[index++];
                }
                check(line[index++] === '"');
                while (line[index] === ' ' || line[index] === '\t') index++;
            } else {
                while (index < line.length && line[index] !== ',') {
                    check(line[index] !== '"');
                    cell += line[index++];
                }
            }
            check(cell.length <= 128 && (index === line.length || line[index] === ','));
            row.push(cell.trim());
        } while (index++ < line.length);
        return row;
    }

    function numeric(cell, optional = false) {
        if (optional && /^(?:|-|—|n\/?a|null|none)$/i.test(cell)) return null;
        const text = cell.replace(/%$/, '').replace(/^([+-]?)[$€£¥]/, '$1');
        check(/^[+-]?(?:(?:\d+|\d{1,3}(?:,\d{3})+)(?:\.\d*)?|\.\d+)(?:e[+-]?\d+)?$/i.test(text));
        const value = Number(text.replace(/,/g, ''));
        check(Number.isFinite(value) && Math.abs(value) <= Number.MAX_SAFE_INTEGER);
        return value;
    }

    function day(cell) {
        check(/^\d{4}-\d\d-\d\d$/.test(cell));
        const date = new Date(cell + 'T00:00:00Z');
        check(Number.isFinite(+date) && date.toISOString().slice(0, 10) === cell);
        return +date / DAY;
    }

    function parse(source) {
        check(typeof source === 'string' && source.length <= 48000);
        check(!/[<>\x00-\x08\x0b\x0c\x0e-\x1f\u202a-\u202e\u2066-\u2069]/.test(source));
        const lines = source.split(/\r?\n/).map(line => line.trim()).filter(Boolean);
        const options = Object.create(null);
        while (lines.length) {
            const match = /^(type|title|unit|stacked|horizontal|target)\s*:\s*(.*)$/i.exec(lines[0]);
            if (!match) break;
            const key = match[1].toLowerCase();
            check(options[key] === undefined && match[2].length <= 128);
            options[key] = match[2].trim();
            lines.shift();
        }
        let type = options.type?.toLowerCase();
        if (type === 'donut' || type === 'doughnut') type = 'pie';
        check(names.has(type) && lines.length >= 2 && lines.length <= 241);
        for (const key of ['stacked', 'horizontal']) {
            check(options[key] === undefined || /^(true|false|yes|no|1|0)$/i.test(options[key]));
        }
        const series = ['bar', 'line', 'area', 'radar'].includes(type);
        const rows = lines.map(csv);
        const [header, ...body] = rows;
        const n = header.length;
        check(header.every(Boolean) && new Set(header).size === n && body.every(row => row.length === n));
        const dimensions = {
            pie: [2], funnel: [2], scatter: [2, 3], heatmap: [2], gauge: [1, 2],
            sankey: [3], candlestick: [5, 6], gantt: [3, 4]
        };
        check(series ? n >= 2 : dimensions[type].includes(n));
        check(!options.target || ['bar', 'line', 'area'].includes(type));
        const data = body.map(row => {
            check(row[0] !== '');
            switch (type) {
            case 'scatter': return [numeric(row[0]), numeric(row[1]), row[2]];
            case 'sankey': check(row[1]); return [row[0], row[1], numeric(row[2])];
            case 'heatmap': return [day(row[0]), numeric(row[1])];
            case 'gantt': return [row[0], day(row[1]), day(row[2]), row[3]];
            case 'gauge': return row.map(value => numeric(value));
            default: return [row[0], ...row.slice(1).map(value => numeric(value, series && type !== 'radar'))];
            }
        });
        const unit = options.unit || '';
        const title = options.title || (['line', 'area', 'bar', 'pie', 'funnel', 'heatmap'].includes(type) && n === 2
            ? header[1] : names.get(type)[isChinese() ? 1 : 0]);
        const enabled = key => /^(true|yes|1)$/i.test(options[key]);
        return { type, title, unit, rows, header, data, target: options.target,
                 horizontal: enabled('horizontal'), stacked: enabled('stacked') };
    }

    function palette(dark) {
        return dark ? {
            background: '#191c22', ink: '#f2f5fb', label: '#bcc5d4', line: '#343a45',
            colors: ['#82afff', '#51cebd', '#bc9aff', '#ffb76b', '#f38eac', '#66c4ec', '#add175', '#ec93eb']
        } : {
            background: '#ffffff', ink: '#182237', label: '#505f76', line: '#e5eaf1',
            colors: ['#316bda', '#0a9789', '#8559ce', '#d87d21', '#d34d75', '#2488ab', '#76943a', '#b953ac']
        };
    }

    const dateLabel = days => new Date(Math.round(days) * DAY).toISOString().slice(0, 10);
    const narrow = (value, count) => {
        const chars = Array.from(String(value));
        return chars.length <= count ? chars.join('') : chars.slice(0, count - 1).join('') + '…';
    };
    function shortNumber(value) {
        if (value === 0) return '0';
        const size = Math.abs(value);
        if (size < 0.001 || size >= 1e12) return Number(value).toExponential(1);
        const index = size >= 1e9 ? 3 : size >= 1e6 ? 2 : size >= 1e3 ? 1 : 0;
        return Number((value / 1000 ** index).toPrecision(4)) + ['', 'k', 'M', 'B'][index];
    }

    function draw(spec, width, theme) {
        const { type, title, unit, header, data, stacked } = spec;
        const { ink, label, line, colors, background } = theme;
        const family = '-apple-system, BlinkMacSystemFont, sans-serif';
        const small = width < 450;
        const axis = {
            axisTick: { show: false }, axisLine: { show: false },
            axisLabel: { color: label, fontSize: 12, hideOverlap: true, margin: 9 },
            splitLine: { show: false }
        };
        const value = {
            ...axis, type: 'value', splitNumber: small ? 4 : 5,
            axisLabel: { ...axis.axisLabel, formatter: shortNumber },
            splitLine: { show: true, lineStyle: { color: line } }
        };
        const labels = data.map(row => row[0]);
        const category = {
            ...axis, type: 'category', data: labels,
            axisLabel: { ...axis.axisLabel, width: Math.floor(width * 0.28), overflow: 'truncate' }
        };
        const option = {
            animation: false, backgroundColor: background, color: colors, useUTC: true,
            textStyle: { fontFamily: family, color: ink, fontSize: 12 },
            title: { text: narrow(title, Math.floor((width - 30) / 15)), left: 10, top: 7,
                     textStyle: { color: ink, fontSize: 15, fontWeight: 600 },
                     subtext: narrow(unit, 28), itemGap: 5,
                     subtextStyle: { color: label, fontSize: 12 } },
            tooltip: { show: false }
        };
        let top = unit ? 66 : 48;
        let height = 0;
        const grid = () => ({ top, bottom: 16, left: 14, right: 20, containLabel: true });
        const legend = names => {
            if (names.length <= 1) return;
            const chars = small ? 8 : 12;
            option.legend = { data: names, top: top - 8, left: 10, right: 10, selectedMode: false,
                              itemWidth: 10, itemHeight: 10, itemGap: 10, icon: 'circle',
                              textStyle: { color: label, fontSize: 12 }, formatter: name => narrow(name, chars) };
            const perRow = Math.max(1, Math.floor((width - 32) / (chars * 12 + 30)));
            top += 23 * Math.ceil(names.length / perRow) + 4;
        };
        const sideLabel = { color: ink, fontSize: 12, width: Math.floor(width * 0.24), overflow: 'truncate' };

        if (['line', 'bar', 'area'].includes(type)) {
            const bar = type === 'bar';
            const horizontal = bar && (spec.horizontal || (small && data.length > 6 && data.length <= 24));
            check(!horizontal || data.length * Math.max(30, stacked ? 30 : (header.length - 1) * 12) <= 1300);
            const keys = header.slice(1);
            legend(keys);
            option.grid = grid();
            option.xAxis = horizontal ? value : { ...category, boundaryGap: bar };
            option.yAxis = horizontal ? { ...category, inverse: true } : value;
            option.series = keys.map((name, i) => {
                const values = data.map(row => row[i + 1]);
                check(values.some(v => v !== null));
                const serie = { name, type: bar ? 'bar' : 'line', data: values,
                    stack: stacked ? 'total' : undefined, barMaxWidth: 25,
                    showSymbol: data.length <= 14, symbol: 'circle', symbolSize: 6, connectNulls: false,
                    lineStyle: { width: 2.5 }, areaStyle: type === 'area' ? { opacity: 0.16 } : undefined };
                if (bar && !stacked && keys.length === 1 && data.length <= 12) {
                    serie.itemStyle = { borderRadius: 3 };
                    serie.label = { show: true, color: ink, position: horizontal ? 'right' : 'top',
                                    formatter: item => shortNumber(item.value), fontSize: 12 };
                    if (horizontal) option.grid.right = 62;
                    else option.grid.top += 14;
                }
                return serie;
            });
            if (spec.target) {
                const [target, caption] = spec.target.split('|').map(part => part.trim());
                const goal = numeric(target);
                option.series[0].markLine = {
                    silent: true, symbol: 'none', lineStyle: { color: label, type: 'dashed' },
                    label: { color: ink, backgroundColor: background, position: 'insideEndTop',
                             formatter: () => narrow(caption || target, 18) },
                    data: [horizontal ? { xAxis: goal } : { yAxis: goal }]
                };
                const measure = horizontal ? option.xAxis : option.yAxis;
                measure.min = bounds => Math.min(0, bounds.min, goal);
                measure.max = bounds => Math.max(0, bounds.max, goal);
            }
            if (horizontal) height = top + 52 + data.length * Math.max(30, stacked ? 30 : keys.length * 12);
        } else if (type === 'pie' || type === 'funnel') {
            check(data.length <= 12 && new Set(labels).size === data.length &&
                  data.every(row => row[1] >= 0) && data.some(row => row[1] > 0));
            const points = data.map(([name, value]) => ({ name, value }));
            const border = { borderColor: background, borderWidth: 2 };
            if (type === 'pie') {
                height = top + Math.max(234, Math.min(360, width * 0.74));
                option.series = [{
                    type, top, bottom: 8, radius: ['36%', '62%'], data: points, itemStyle: border,
                    labelLine: { length: 8, length2: 5 },
                    label: { ...sideLabel, alignTo: 'edge', edgeDistance: 10, lineHeight: 16,
                             formatter: p => narrow(p.name, small ? 5 : 9) + '\n' + p.percent + '%' }
                }];
            } else {
                height = top + Math.max(200, data.length * 35);
                option.series = [{
                    type, sort: 'none', top, bottom: 12, left: 14, right: '44%', data: points,
                    itemStyle: border, label: { ...sideLabel, position: 'right', width: width * 0.36,
                        formatter: p => narrow(p.name, 6) + '  ' + shortNumber(p.value) }
                }];
            }
        } else if (type === 'radar') {
            check(data.length >= 3 && data.length <= 12 && data.every(row => row.slice(1).every(v => v >= 0)));
            const series = header.slice(1);
            legend(series);
            const max = Math.max(1, ...data.flatMap(row => row.slice(1)));
            const radius = Math.min(150, width * 0.29);
            height = top + radius * 2 + 78;
            option.radar = {
                radius, center: [width / 2, top + radius + 33], splitNumber: 4, axisNameGap: 7,
                axisLine: { lineStyle: { color: line } }, splitLine: { lineStyle: { color: line } },
                axisName: { color: label, formatter: name => narrow(name, small ? 4 : 7) },
                splitArea: { show: false }, indicator: labels.map(name => ({ name, min: 0, max }))
            };
            option.series = [{ type, symbolSize: 5, areaStyle: { opacity: 0.10 },
                data: series.map((name, i) => ({ name, value: data.map(row => row[i + 1]) })) }];
        } else if (type === 'scatter') {
            const groups = Array.from(new Set(data.map(row => row[2] || header[1])));
            check(groups.length <= 8);
            legend(groups);
            option.grid = { ...grid(), top: top + 16, bottom: 36 };
            option.xAxis = { ...value, scale: true, name: narrow(header[0], 14), nameLocation: 'middle', nameGap: 31 };
            option.yAxis = { ...value, scale: true, name: narrow(header[1], 10), nameGap: 8, nameTextStyle: { align: 'left' } };
            option.series = groups.map(name => ({
                type, name, symbolSize: 9, itemStyle: { opacity: 0.82 },
                data: data.filter(row => (row[2] || header[1]) === name).map(([x, y]) => [x, y])
            }));
        } else if (type === 'heatmap') {
            const start = Math.min(...labels);
            const monday = start - (new Date(start * DAY).getUTCDay() + 6) % 7;
            const weeks = Math.floor((Math.max(...labels) - monday) / 7) + 1;
            check(weeks <= 54 && new Set(labels).size === labels.length);
            const values = data.map(row => row[1]);
            const min = Math.min(...values), max = Math.max(...values);
            const weekdays = isChinese() ? ['一','二','三','四','五','六','日'] : ['Mon','Tue','Wed','Thu','Fri','Sat','Sun'];
            height = top + weeks * 24 + 94;
            option.grid = { ...grid(), bottom: 62 };
            option.xAxis = { ...axis, type: 'category', data: weekdays };
            option.yAxis = { ...axis, type: 'category', inverse: true,
                data: Array.from({ length: weeks }, (_, i) => dateLabel(monday + i * 7).slice(5)) };
            option.visualMap = { min, max: max === min ? min + 1 : max, orient: 'horizontal', bottom: 4, left: 'center',
                itemWidth: 10, itemHeight: 116, text: [shortNumber(max), shortNumber(min)],
                inRange: { color: [line, colors[0]] }, textStyle: { color: label } };
            option.series = [{ type, itemStyle: { borderColor: background, borderWidth: 2 },
                data: data.map(([d, n]) => [(d - monday) % 7, Math.floor((d - monday) / 7), n]) }];
        } else if (type === 'gauge') {
            const [amount, max = 100] = data[0];
            check(data.length === 1 && max > 0 && amount >= 0 && amount <= max);
            height = top + 211;
            option.series = [{
                type, startAngle: 210, endAngle: -30, min: 0, max, radius: 104, center: [width / 2, top + 113],
                axisLine: { lineStyle: { width: 14, color: [[1, line]] } },
                progress: { show: true, roundCap: true, width: 14 }, pointer: { show: false },
                axisTick: { show: false }, splitLine: { show: false }, axisLabel: { show: false },
                detail: { color: ink, offsetCenter: [0, 0], fontSize: 25, formatter: shortNumber },
                title: { color: label, offsetCenter: [0, 38], fontSize: 12 },
                data: [{ value: amount, name: '/ ' + shortNumber(max) }]
            }];
        } else if (type === 'sankey') {
            // IDs are generated locally. Reject cycles before handing a flow graph to the layout engine.
            const nodes = Array.from(new Set(data.flatMap(row => row.slice(0, 2))));
            check(nodes.length >= 2 && nodes.length <= 40 && data.every(row => row[2] > 0));
            const ids = new Map(nodes.map((name, i) => [name, String(i)]));
            const done = new Set(), active = new Set();
            function visit(name) {
                if (done.has(name)) return;
                check(!active.has(name));
                active.add(name);
                for (const [from, to] of data) if (from === name) visit(to);
                active.delete(name);
                done.add(name);
            }
            nodes.forEach(visit);
            const sinks = new Set(nodes);
            for (const [from] of data) sinks.delete(from);
            height = top + Math.max(218, nodes.length * 18);
            option.series = [{
                type, top, left: 14, right: 14, bottom: 14, layoutIterations: 12, nodeWidth: 10, nodeGap: 12,
                label: { ...sideLabel, formatter: p => nodes[Number(p.name)] },
                lineStyle: { color: 'source', opacity: 0.24, curveness: 0.5 },
                data: nodes.map(name => ({ name: ids.get(name), label: { position: sinks.has(name) ? 'left' : 'right' } })),
                links: data.map(([from, to, value]) => ({ source: ids.get(from), target: ids.get(to), value }))
            }];
        } else if (type === 'candlestick') {
            const volume = header.length > 5;
            check(data.every(([, open, high, low, close, amount]) =>
                low <= Math.min(open, close) && high >= Math.max(open, close) && (!volume || amount >= 0)));
            const [up, down] = [colors[1], colors[4]];
            height = top + (volume ? 312 : 248);
            option.grid = [{ ...grid(), bottom: volume ? 98 : 16 }];
            option.xAxis = [{ ...category, axisLabel: { ...category.axisLabel, show: !volume } }];
            option.yAxis = [{ ...value, scale: true }];
            option.series = [{ type, itemStyle: { color: up, color0: down, borderColor: up, borderColor0: down },
                data: data.map(([, open, high, low, close]) => [open, close, low, high]) }];
            if (volume) {
                option.grid.push({ ...grid(), top: height - 92 });
                option.xAxis.push({ ...category, gridIndex: 1 });
                option.yAxis.push({ ...value, gridIndex: 1, splitNumber: 2 });
                option.series.push({ type: 'bar', xAxisIndex: 1, yAxisIndex: 1,
                    data: data.map(row => ({ value: row[5], itemStyle: { color: row[4] >= row[1] ? up : down } })) });
            }
        } else if (type === 'gantt') {
            const start = Math.min(...data.map(row => row[1]));
            const end = Math.max(...data.map(row => row[2]));
            check(data.every(row => row[2] >= row[1]) && end - start <= 3650 && data.length <= 40);
            const groups = Array.from(new Set(data.map(row => row[3]).filter(Boolean)));
            check(groups.length <= 8);
            height = top + 56 + data.length * 33;
            option.grid = { ...grid(), right: 32 };
            option.xAxis = { ...value, min: start, max: end + 1, minInterval: 1,
                axisLabel: { ...axis.axisLabel, formatter: d => dateLabel(d).slice(5), showMaxLabel: false } };
            option.yAxis = { ...category, inverse: true,
                axisLabel: { ...category.axisLabel, interval: 0, formatter: (name, i) =>
                    data[i][3] ? narrow(data[i][3], 3) + ' · ' + name : name } };
            option.series = [{
                type: 'custom', encode: { x: [1, 2], y: 0 },
                data: data.map(([, from, to, group], i) => [i, from, to + 1, Math.max(0, groups.indexOf(group))]),
                renderItem: (_, api) => {
                    const y = api.value(0);
                    const a = api.coord([api.value(1), y]);
                    const b = api.coord([api.value(2), y]);
                    return { type: 'rect', shape: { x: a[0], y: a[1] - 8, width: b[0] - a[0], height: 16, r: 4 },
                             style: { fill: colors[api.value(3)] } };
                }
            }];
        }
        return { option, height: Math.max(220, Math.min(1480, Math.ceil(height || top + 236))) };
    }

    window.inkBotChart = function (source, dark, width) {
        const spec = parse(source);
        const w = Math.max(260, Math.min(1024, Math.round(Number(width) || 430)));
        const { option, height } = draw(spec, w, palette(dark));
        const chart = window.echarts.init(null, null, { renderer: 'svg', ssr: true, width: w, height });
        try {
            chart.setOption(option);
            const svg = chart.renderToSVGString({ useViewBox: true });
            check(svg.length <= 1500000 && /^<svg\s/.test(svg) &&
                  !/<(?:script|foreignObject|image|iframe|object|embed)\b|\son\w+\s*=|(?:xlink:)?href\s*=/i.test(svg));
            const title = spec.title + (spec.unit ? ' · ' + spec.unit : '');
            return { svg, rows: spec.rows, title };
        } finally {
            chart.dispose();
        }
    };
})();
