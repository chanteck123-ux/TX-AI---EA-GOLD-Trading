// Offline comparison of two pinned S4 archives. Requires Node.js 18+ and no packages.
'use strict';
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const assert = require('node:assert/strict');

const run = 'S4B4B1_FULLAUGUST_D250_20261014T133218Z_f3df8aa4';
const docs = path.join(process.env.USERPROFILE || '', 'Documents', 'Codex');
const leanRoot = process.argv[2] || path.join(docs, '2026-09-10', 'v1-2-ea-mt5', 'outputs', 'TradingBrain_S4_B4B1_20261014');
const nativeRoot = process.argv[3] || path.join(docs, 'outputs', 's4-core-parity-20261206', 'PARITY01', 'Candidate', 'AUG');
const leanReceipt = '1a8e06fa532764dac0faf5514e95ee045f4db1cc8839224347e5c49d628621a5';
const mtReceipt = '2eda996022e1f8b40a725fe031fe7acd6041c25074e73c0cc98aa47a35aedde8';
function checked(file, expected, encoding = 'utf8') {
    const bytes = fs.readFileSync(file);
    assert.equal(crypto.createHash('sha256').update(bytes).digest('hex'), expected, file);
    return bytes.toString(encoding).replace(/^\uFEFF/, '');
}
const manifest = JSON.parse(checked(path.join(leanRoot, 'MANIFEST.json'), leanReceipt));
const native = JSON.parse(checked(path.join(nativeRoot, 'native_result.json'), mtReceipt));
assert.equal(native.run_id, 'EE15EE43');
function lean(name) {
    const key = ['runs', run, name].join('\\');
    return checked(path.join(leanRoot, 'runs', run, name), manifest.find(record => record.path === key).sha256);
}
function mt(name, encoding) {
    return checked(path.join(nativeRoot, name), native.evidence_sha256[name], encoding);
}
function records(name) {
    return lean(name + '.jsonl').trim().split(/\r?\n/).map(line => JSON.parse(line));
}
function audit(name) {
    // The archived audit dialect has a plain header followed by quoted single-line rows.
    const lines = mt('audit/' + native.run_id + '_' + name + '.csv').trim().split(/\r?\n/);
    const header = lines.shift().split(',');
    return lines.map(line => {
        const fields = line.slice(1, -1).split('","');
        assert.equal(fields.length, header.length, name);
        const row = Object.fromEntries(header.map((col, i) => [col, fields[i]]));
        assert.equal(row.run_id, native.run_id);
        row.data = Object.fromEntries(row.detail.split(';').filter(s => s.includes('=')).map(s => s.split('=')));
        return row;
    });
}
function index(rows, key) {
    const map = new Map(rows.map(row => [key(row), row]));
    assert.equal(map.size, rows.length, 'Duplicate ID in ' + key);
    return map;
}
function near(a, b, field) {
    assert.ok(Math.abs(Number(a) - Number(b)) < 1e-8, field + ': ' + a + ' / ' + b);
}
function stamp(s) {
    return Date.parse(s.replaceAll('.', '-').replace(' ', 'T') + 'Z') / 1000;
}
function server(ms) {
    return new Date(ms).toISOString().slice(0, 23).replace('T', ' ');
}
const result = JSON.parse(lean('RESULT.json'));
assert.equal(result.run_id, run);
const contract = audit('contract_snapshot')[0].data;
assert.equal(contract.build, '6380');
assert.equal(contract.enabled_strategies, 'S4');
assert.equal(result.initial_capital_usd, native.scenario.deposit);
assert.equal(result.latency_ms, native.scenario.execution_delay_ms);
const report = mt('report/' + path.win32.basename(native.report_html), 'utf16le');
const htmlDeals = [];
for (const row of report.matchAll(/<tr\b[^>]*>([\s\S]*?)<\/tr>/gi)) {
    const cells = [...row[1].matchAll(/<td\b[^>]*>(.*?)<\/td>/gi)].map(cell => cell[1].trim());
    if (cells[2] === 'GOLD' && ['in', 'out'].includes(cells[4])) htmlDeals.push(cells);
}
const html = index(htmlDeals, cells => cells[1]);
const nativeTrades = index(audit('complete_trades').map(row => row.data), t => t.setup);
const mtFills = index(audit('deals').map(row => row.data), t => t.position_id + '/' + t.entry);
const leanTrades = index(records('trades'), t => t.setup);
const fills = index(JSON.parse(lean(run + '-order-events.json')).filter(row => row.status === 'filled'), row => row.orderId);
const requests = index(records('orders').filter(r => r.event === 'RESERVED'), r => r.key);
const reservations = index(audit('orders_audit').filter(r => r.event === 'RESERVED'), r => r.key);
const timing = index(records('b4b1_entries'), r => r.Book);
const signalRows = records('signals');
const armed = index(audit('signals').filter(r => r.strategy_id === 'S4' && r.event === 'ARMED'), r => r.key);
assert.equal(index(signalRows, s => s.key).size, armed.size);
for (const s of signalRows) {
    const m = armed.get(s.key);
    assert.equal(m.event, s.event);
    assert.equal(m.data.structure, s.structure);
    assert.equal(Number(m.time_msc), s.server_msc);
    for (const field of ['trigger', 'expires', 'direction', 'sl', 'atr']) near(s[field], m.data[field], field);
    near(s.reference, m.data.ref, 'reference');
}
const decisions = records('decisions');
const nativeGate = audit('decision_log');
assert.equal(decisions.length, nativeGate.length);
for (const [i, d] of decisions.entries()) {
    const m = nativeGate[i];
    assert.deepEqual([d.server_msc, d.key, d.reason], [Number(m.time_msc), m.key, m.event], 'gate ' + i);
    for (const k of ['equity', 'initial_risk', 'equity_risk']) near(d[k], m.data[k], k);
}
const positions = leanTrades.size;
for (const ledger of [nativeTrades, requests, reservations, timing]) assert.equal(ledger.size, positions);
for (const ledger of [html, mtFills, fills]) assert.equal(ledger.size, 2 * positions);
const rows = [];
const seen = new Set();
const seenTickets = new Set();
const seenPositions = new Set();
const offsets = new Set();
for (const [setup, t] of leanTrades) {
    assert.ok(armed.has(setup));
    const m = nativeTrades.get(setup);
    assert.ok(!seenPositions.has(m.position_id), 'Reused MT5 position');
    seenPositions.add(m.position_id);
    const r = requests.get(setup);
    const mr = reservations.get(setup);
    const timingRow = timing.get(t.position_id);
    assert.equal(r.book, t.position_id);
    assert.equal(r.server_msc, Number(mr.time_msc));
    const offset = stamp(mr.server_time) - stamp(mr.utc_time);
    offsets.add(offset);
    for (const k of ['volume', 'planned_price', 'sl', 'tp', 'risk', 'budget']) near(r[k], mr.data[k], k);
    assert.equal(t.entry_msc, timingRow.SubmitRowMs);
    assert.ok(timingRow.QuoteRowMs <= timingRow.DeadlineMs && timingRow.DeadlineMs < timingRow.CrossingRowMs);
    assert.ok(timingRow.CrossingRowMs <= timingRow.SubmitRowMs);
    assert.equal(r.due_msc, timingRow.DeadlineMs);
    assert.equal(r.due_msc, r.server_msc + result.latency_ms);
    near(t.entry, timingRow.B4B1Price, 'entry model price');
    const legs = t.order_ids.map((id, side) => {
        const l = fills.get(id);
        const d = mtFills.get(m.position_id + '/' + side);
        const h = html.get(d.deal_ticket);
        assert.equal(h[4], side ? 'out' : 'in');
        assert.equal(h[3], l.direction);
        assert.equal(l.symbolValue, 'GOLD');
        assert.equal(l.orderFeeCurrency, 'USD');
        assert.equal(l.algorithmId, run);
        near(l.fillQuantity, t.volume * t.direction * (side ? -1 : 1), 'signed lots');
        near(Math.abs(l.fillQuantity), h[5], 'report lots');
        near(d.volume, h[5], 'audit lots');
        near(l.fillPrice, h[6], 'fill price');
        near(l.orderFeeAmount, -Number(h[8]), 'commission');
        near(d.commission, h[8], 'audit commission');
        near(d.profit, h[10], 'audit gross');
        near(d.swap, h[9], 'audit swap');
        near(d.fee, 0, 'other fee');
        near(d.net, Number(d.profit) + Number(d.commission) + Number(d.swap), 'MT5 deal net');
        const ms = Math.round(l.time * 1000) + offset * 1000;
        const sec = stamp(h[0]);
        assert.equal(ms, side ? t.exit_msc : t.entry_msc);
        assert.equal(sec, Number(side ? m.exit_time : m.entry_time));
        assert.ok(!seen.has(id), 'Reused LEAN fill');
        assert.ok(!seenTickets.has(d.deal_ticket), 'Reused MT5 fill');
        seen.add(id);
        seenTickets.add(d.deal_ticket);
        return { id, ticket: d.deal_ticket, price: l.fillPrice, cost: l.orderFeeAmount, gross: Number(h[10]),
            lean: server(ms), mt: h[0], delta: Math.floor(ms / 1000) - sec };
    });
    assert.equal(legs.length, 2);
    const [entry, exit] = legs;
    near(entry.price, t.entry, 'entry');
    near(t.volume, m.volume, 'matched volume');
    near(t.gross, entry.gross + exit.gross, 'report gross');
    near(t.gross, m.profit, 'gross');
    near(t.commission, entry.cost + exit.cost, 'fees');
    near(t.commission, -Number(m.commission), 'closed commission');
    near(t.swap, m.swap, 'swap');
    near(m.fee, 0, 'closed fee');
    near(t.net, m.net, 'net');
    near(t.gross - t.commission + t.swap, t.net, 'recalculated net');
    assert.equal(m.exit_reason, {TP: '5', SL: '4', SL_AFTER_BE: '4'}[t.exit_reason]);
    rows.push({setup, lean_book: t.position_id, mt_position: m.position_id, lean_in: entry.id, lean_out: exit.id,
        mt_in: entry.ticket, mt_out: exit.ticket, request_server: server(r.server_msc), lean_quote: server(timingRow.QuoteRowMs),
        lean_deadline: server(r.due_msc), lean_next_quote: server(timingRow.CrossingRowMs),
        lean_entry_after_deadline_ms: t.entry_msc - r.due_msc,
        deadline_second_delta: Math.floor(r.due_msc / 1000) - Number(m.entry_time),
        lean_entry: entry.lean, mt_entry: entry.mt, entry_second_delta: entry.delta, lean_exit: exit.lean, mt_exit: exit.mt,
        exit_second_delta: exit.delta, direction: t.direction, lots: t.volume, entry_price: entry.price, exit_price: exit.price,
        reason: t.exit_reason, gross_usd: m.profit, commission_usd: m.commission, swap_usd: m.swap, net_usd: m.net});
}
assert.equal(seen.size, fills.size);
assert.equal(seenTickets.size, html.size);
rows.sort((a, b) => a.lean_entry.localeCompare(b.lean_entry));
const diffs = rows.filter(r => r.entry_second_delta || r.exit_second_delta);
const sum = key => Number(rows.reduce((total, r) => total + Number(r[key]), 0).toFixed(8));
const stats = audit('tester_statistics')[0].data;
const lags = rows.map(row => row.lean_entry_after_deadline_ms);
assert.ok(lags.every(ms => Number.isSafeInteger(ms) && ms >= 0));
near(sum('net_usd'), stats.net_profit, 'tester net');
near(sum('net_usd'), result.lifecycle.net_usd, 'C# net');
const summary = {
    scope: '2026-08 used S4 development archives only. No RE28 candidate, OOS or fresh engine run.',
    lean_run: run, mt5_run: native.run_id, mt5_build: contract.build, lean_manifest_sha256: leanReceipt,
    mt5_receipt_sha256: mtReceipt, deposit_usd: native.scenario.deposit, configured_delay_ms: result.latency_ms,
    server_utc_offset_seconds: [...offsets], mt5_fill_resolution: 'seconds from deal HTML, confirmed in complete_trades',
    matched_signals: armed.size, matched_gate_events: decisions.length, matched_reservations: requests.size,
    matched_price_volume_fees: fills.size, matched_complete_positions_net: rows.length,
    entry_seconds_matched: rows.filter(r => r.entry_second_delta === 0).length,
    exit_seconds_matched: rows.filter(r => r.exit_second_delta === 0).length,
    deadline_matches_mt5_second: rows.filter(r => r.deadline_second_delta === 0).length,
    lean_entry_after_deadline_ms: {
        min: Math.min(...lags), max: Math.max(...lags), mean: sum('lean_entry_after_deadline_ms') / rows.length
    },
    different_second_rows: diffs, net_usd: sum('net_usd'), commission_usd: sum('commission_usd'), lots: sum('lots'),
    lean_closed_net_pf: result.lifecycle.profit_factor, mt5_native_pf: Number(stats.profit_factor),
    timing_status: diffs.length ? 'FILL_SECOND_MISMATCH' : 'MATCH_AT_SECOND_RESOLUTION'
};
const csv = [Object.keys(rows[0]).join(','), ...rows.map(row => Object.values(row).join(','))].join('\n') + '\n';
for (const [file, body] of [['paired_trades.csv', csv], ['comparison.json', JSON.stringify(summary, null, 2) + '\n']]) {
    const target = path.join(__dirname, file);
    const temp = target + '.' + process.pid + '.tmp';
    fs.writeFileSync(temp, body, { flag: 'wx' });
    fs.renameSync(temp, target);
}
console.log(JSON.stringify(summary, null, 2));
