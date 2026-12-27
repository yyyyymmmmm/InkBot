// Run with node --test scripts/tests/inkbot-chart.test.cjs. Uses the exact offline app library.
const { test } = require('node:test');
const { spawnSync } = require('node:child_process');
const assert = require('node:assert/strict');
const echarts = require('../../App/Resources/Diagrams/echarts.min.js');
global.window = { echarts, navigator: { language: 'zh-Hans' } };
require('../../App/Resources/Diagrams/InkBotChart.js');
const chart = window.inkBotChart;

const examples = {
    bar: 'horizontal: true\ntarget: 24 | 目标\n日期,数量\n周一,12\n周二,18',
    area: 'stacked: true\n日,一组,二组\n甲,2,8\n乙,8,4\n丙,2,2',
    line: '时间,数量\n甲,2\n乙,\n丙,5',
    pie: '类别,数量\n甲,5\n乙,8\n丙,2',
    radar: '指标,初版,终版\n速度,15,22\n质量,19,18\n成本,21,16',
    funnel: '阶段,人数\n查看,18\n试用,12\n订阅,3',
    scatter: '时长,次数,分类\n6,4,甲\n3,5,乙',
    heatmap: '日,数量\n2024-02-29,15\n2024-03-04,24',
    sankey: '来源,去向,数量\n一,二,20\n二,三,5\n二,四,15',
    gauge: '值,上限\n8,10',
    candlestick: '日期,开,高,低,收,量\n周一,1,5,1,4,48\n周二,4,5,2,3,12',
    gantt: '任务,开始,结束,分组\n核对,2025-01-01,2025-01-02,甲\n交付,2025-01-02,2025-01-04,乙'
};

for (const [type, data] of Object.entries(examples)) {
    test(type + ' offline light and dark SVG and data', () => {
        const source = 'type: ' + type + '\ntitle: 图表样例\n' + data;
        for (const dark of [false, true]) {
            const { svg, rows, title } = chart(source, dark, 430);
            assert.equal(title, '图表样例');
            assert.ok(rows.length > 1);
            assert.equal(rows.at(-1).join(','), data.split('\n').at(-1));
            assert.match(svg, /^<svg\s[^>]*width="430"[^>]*>/);
            assert.match(svg, /viewBox="0 0 430 \d+"/);
            assert.match(svg, /图表样例/);
            assert.match(svg, /<path\b/);
            // A case-insensitive NaN also matches the SVG attribute dominant-baseline.
            assert.doesNotMatch(svg, /NaN|Infinity/);
            assert.doesNotMatch(svg, /<script|<foreignObject|<image|\shref=/i);
        }
    });
}

test('CSV quoting, units, missing cells, small viewport and output bounds', () => {
    const source = 'type: line\r\ntitle: A & B\r\nunit: ms\r\n时段,甲,乙\r\n"一, ""二""","1,000.00",\r\n三,0,8';
    const result = chart(source, false, 10);
    assert.equal(result.title, 'A & B · ms');
    assert.deepEqual(result.rows, [['时段', '甲', '乙'], ['一, "二"', '1,000.00', ''], ['三', '0', '8']]);
    assert.match(result.svg, /width="260"/);
    assert.match(result.svg, /A &amp; B/);
    assert.match(chart(source, true, 5000).svg, /width="1024"/);
});

test('malformed inputs, unsafe text, cycles, and implausible values are rejected', () => {
    const invalid = [
        'title: no type\nu,v\na,1', 'type: unknown\nu,v\na,1', 'type: pie\nu,v\na,-1',
        'type: line\nu,v\na,NaN', 'type: line\nu,v\na,1e500', 'type: area\nu,v\na,1,2',
        'type: bar\nu,v\n"unclosed,10', 'type: bar\nu,v\na,1\nb,nope',
        'type: line\nu,v\n<script>throw 1</script>,1', 'type: bar\ntitle: <img src=x>\nu,v\na,3',
        'type: heatmap\ndate,v\n2025-02-29,2', 'type: gantt\nu,d,e\nA,2024-08-03,2024-08-02',
        'type: gauge\nv,max\n10,0', 'type: sankey\nfrom,to,value\na,b,1\nb,a,2',
        'type: candlestick\nd,o,h,l,c\na,5,3,1,4', 'type: bar\nu,v\n' + 'a,1\n'.repeat(241)
    ];
    for (const input of invalid) assert.throws(() => chart(input, false, 430));
});

test('SVG output can be parsed as XML before rasterization', context => {
    const collection = Object.entries(examples).flatMap(([type, data]) =>
        [false, true].map(dark => chart('type: ' + type + '\ntitle: A & B\n' + data, dark, 430).svg));
    const result = spawnSync('xmllint', ['--nonet', '--noout', '-'], {
        input: '<collection>' + collection.join('') + '</collection>', encoding: 'utf8'
    });
    if (result.error?.code === 'ENOENT') return context.skip('xmllint unavailable');
    assert.equal(result.status, 0, result.stderr);
});
