// LIFECORE — shared iOS and Web engine. Keep in sync with the PC travel rules.
'use strict';
var RouteKit=(()=>{
// Calendar projections only. Source events stay intact.
const MINUTE = 60000;
const defaults = { before: 30, after: 30 };
const off = { before: 0, after: 0 };
const normalize = (s) =>
  String(s || "")
    .normalize("NFKC")
    .trim()
    .toLowerCase();
const isTrip = (s) =>
  /^(?:[【[(]?(?:移動|往路|復路|帰宅|帰路|出発|通勤|通学|電車移動|徒歩移動)|行き[：:・\s]|帰り[：:・\s])|(?:へ|まで|に|の|から|[・\s])移動(?:中|する|時間|[\s(・:]|$)|→/.test(
    s,
  );
const remote =
  /\bonline\b|オンライン|リモート|在宅|電話会議|ビデオ通話|ウェビナー|web\s*会議|zoom|google\s*meet|microsoft\s*teams|\b(?:teams|webex|discord|skype)\b|meet\.google\.com/i;

function timed(e) {
  return (
    [0, 1, 3].includes(e.src) &&
    !e.marker &&
    !e.start?.date &&
    !e.all_day &&
    e.status !== "cancelled" &&
    Number.isFinite(e.from) &&
    Number.isFinite(e.to) &&
    e.to > e.from
  );
}
function canTravel(e) {
  return timed(e) && !isTrip(normalize(e.summary));
}
function physical(e) {
  if (!canTravel(e)) return false;
  const title = normalize(e.summary);
  const location =
    normalize(e.location) ||
    normalize(
      normalize(e.description).match(
        /(?:^|\n)\s*(?:場所|会場|住所|集合場所)\s*:\s*([^\n]+)/,
      )?.[1],
    );
  if (
    remote.test(title + " " + location) ||
    /^(?:自宅|自分の家|家|home|未定|未設定|未確定|なし|tbd|自宅作業|電話|通話|online)$/.test(
      location,
    ) ||
    /自宅で|自宅作業|キャンセル|中止|予約を?(?:取る|する)|予約確認/.test(title)
  )
    return false;
  if (location)
    return (
      !/^(?:https?:\/\/|www\.)/.test(location) ||
      /^https:\/\/(?:maps\.app\.goo\.gl\/|maps\.google\.|(?:www\.)?google\.(?:com|co\.jp)\/maps)/.test(
        location,
      )
    );
  return /現地集合|現地撮影|対面(?:で|打ち合わせ|面談|会議)|(?:駅|会場|店|空港)(?:前)?(?:に|で)?集合|(?:へ|に)(?:行く|向かう|伺う)|^(?:通院|出社|登校|外出|訪問|歯医者|美容院|学校)(?:$|[\s(・:])/.test(
    title,
  );
}
function travelKey(e) {
  const id = e.id || (e.task_id && "task-" + e.task_id);
  return id ? JSON.stringify([e.src, id]) : null;
}
function minutesFor(e, settings) {
  const custom = settings?.[travelKey(e)];
  if (
    custom &&
    ["before", "after"].every(
      (k) => Number.isInteger(custom[k]) && custom[k] >= 0 && custom[k] <= 720,
    )
  )
    return custom;
  return physical(e) ? defaults : off;
}
const overlaps = (a, b) => a.from < b.to && a.to > b.from;

// Only structured locations are routed. Titles, descriptions and attendees
// never become lookup parameters.
function legKey(source, before, previous) {
  if (!source.location || (previous && !previous.location)) return null;
  return JSON.stringify({
    event:
      travelKey(source) ||
      JSON.stringify([source.src, source.from, source.to, source.location]),
    before,
    at: before ? source.from : source.to,
    start: before ? previous?.location || null : source.location,
    goal: before ? source.location : null,
  });
}
// Input is the sorted, de-duplicated calendar feed including the adjacent days.
// Keep these projections separate from task IDs, actual work and editable plans.
function travelBlocks(events, settings, routes = {}) {
  const plans = events.filter(timed);
  const manual = plans.filter((e) => isTrip(normalize(e.summary)));
  const visits = plans
    .filter(canTravel)
    .map((e) => ({ e, ...minutesFor(e, settings) }))
    .filter((v) => v.before || v.after);
  const blocks = [],
    seen = new Set();
  function add(source, direction, minutes, previous) {
    if (!minutes) return;
    const before = direction === "before";
    const custom = !!settings?.[travelKey(source)];
    const routeKey = custom ? null : legKey(source, before, previous);
    const route = routeKey && routes[routeKey];
    if (route?.minutes === 0 && !route.changed) return;
    const routed =
      Number.isInteger(route?.minutes) &&
      route.minutes > 0 &&
      route.minutes <= 720;
    if (routed) minutes = route.minutes;
    const from = before ? source.from - minutes * MINUTE : source.to;
    const block = {
      from,
      to: from + minutes * MINUTE,
      src: 4,
      source,
      direction,
      routeKey,
      route,
      routed,
      minutes,
      custom,
      direct: !!previous,
      summary:
        "移動・" +
        (previous ? "次の会場へ" : before ? "行き" : "帰り") +
        (route?.changed
          ? " 要更新 "
          : routed
            ? " 経路 "
            : custom
              ? " 指定 "
              : " 仮 ") +
        minutes +
        "分　" +
        source.summary,
    };
    if (manual.some((m) => overlaps(m, block))) return;
    const signature = JSON.stringify([
      from,
      block.to,
      direction,
      normalize(source.location),
      source.summary,
    ]);
    if (seen.has(signature)) return;
    seen.add(signature);
    block.conflict = plans.some((p) => overlaps(p, block));
    blocks.push(block);
  }
  for (let i = 1; i < visits.length; i++) {
    const prev = visits[i - 1],
      next = visits[i];
    const gap = (next.e.from - prev.e.to) / MINUTE;
    if (
      gap < 0 ||
      settings?.[travelKey(prev.e)] ||
      settings?.[travelKey(next.e)]
    )
      continue;
    // If the two calculated journeys via home no longer fit, look up a direct trip.
    const back = routes[legKey(prev.e, false)]?.minutes;
    const out = routes[legKey(next.e, true)]?.minutes;
    if (gap > 60 && !(back > 0 && out > 0 && back + out > gap)) continue;
    const samePlace =
      normalize(prev.e.location) &&
      normalize(prev.e.location) === normalize(next.e.location);
    if (samePlace) {
      prev.after = next.before = 0;
    } else if (prev.after && next.before) {
      prev.after = 0;
      next.previous = prev.e;
    }
  }
  for (const { e, before, after, previous } of visits) {
    add(e, "before", before, previous);
    add(e, "after", after);
  }
  return blocks;
}
const minute = 60000,
  transit = "https://api.transit.ls8h.com/api/v1/";
const geo = "https://japanese-addresses-v2.geoloniamaps.com/api/ja";
const norm = (s) =>
  String(s ?? "")
    .normalize("NFKC")
    .trim();
class RouteError extends Error {}
function fail(code) {
  throw new RouteError(code);
}
const point = (lat, lon) =>
  Number.isFinite(lat) &&
  Number.isFinite(lon) &&
  lat >= 20 &&
  lat <= 46 &&
  lon >= 122 &&
  lon <= 154
    ? "geo:" + lat + "," + lon
    : null;
function place(value) {
  if (typeof value !== "string" || value.length > 350) return null;
  const s = norm(value)
    .replace(/^日本[、,\s]*/, "")
    .replace(/^〒?\s*\d{3}-?\d{4}[\s,、]*/, "")
    .trim();
  if (/^\d{2}(?:\.\d+)?\s*,\s*\d{3}(?:\.\d+)?$/.test(s)) {
    const word = point(...s.split(",").map(Number));
    return word && { type: "point", word };
  }
  if (/^[\p{L}ー・々ヶ]{1,30}駅$/u.test(s)) return { type: "station", word: s };
  const m = s.match(
    /^([\p{L}々ヶー\d\s]{1,45}?[市区郡町村][\p{L}々ヶー\d\s]{0,40}?\d+(?:(?:丁目|番地?の?|号|[-‐−ー])\d+){0,3}(?:番地?|号)?)(?:[\s,、(]|$|(?<=号))/u,
  );
  return m ? { type: "address", word: m[1].replace(/\s/g, "") } : null;
}
const jst = (t) => new Date(t + 9 * 3600000).toISOString();
function routeResult(data, before, at) {
  const date = jst(at).slice(0, 10);
  if (
    data?.timezone !== "Asia/Tokyo" ||
    data.date !== date.replaceAll("-", "") ||
    data.type !== (before ? "arrival" : "departure")
  )
    fail("noRoute");
  const base = Date.parse(date + "T00:00:00+09:00");
  const options = [];
  for (const j of data.journeys || []) {
    if (!Number.isFinite(j.departureSecs) || !Number.isFinite(j.arrivalSecs))
      continue;
    const from = base + j.departureSecs * 1000,
      to = base + j.arrivalSecs * 1000;
    const minutes = Math.ceil((before ? at - from : to - at) / minute);
    if (
      to > from &&
      minutes > 0 &&
      minutes <= 720 &&
      (before ? to <= at : from >= at)
    )
      options.push({ from, to, minutes });
  }
  if (!options.length) fail("noRoute");
  return options.sort((a, b) => a.minutes - b.minutes)[0];
}
// Geolonia Japanese Addresses v2 (CC BY 4.0). Resolve the street number
// locally from the town's byte range. Never use a whole-town centroid.
function* address(word) {
  const directory = yield {url:geo + ".json"};
  const candidates = [];
  for (const { pref, cities } of directory.data)
    for (const { city } of cities) {
      for (const prefix of [pref + city, city]) {
        if (word.startsWith(prefix))
          candidates.push({ pref, city, rest: word.slice(prefix.length) });
      }
    }
  candidates.sort((a, b) => a.rest.length - b.rest.length);
  if (
    !candidates.length ||
    candidates[1]?.rest.length === candidates[0].rest.length
  )
    fail("place");
  const { pref, city, rest } = candidates[0];
  const url =
    geo + "/" + encodeURIComponent(pref) + "/" + encodeURIComponent(city);
  const towns = (yield {url:url + ".json"}).data;
  const matches = [];
  for (const town of towns) {
    const name = (town.oaza_cho || "") + (town.koaza || "");
    if (!rest.startsWith(name)) continue;
    let tail = rest.slice(name.length);
    if (town.chome) {
      const prefixes = [
        town.chome,
        town.chome_n + "丁目",
        ...["-", "‐", "−", "ー"].map((sep) => town.chome_n + sep),
      ];
      const part = prefixes.find((v) => tail.startsWith(v));
      if (!part) continue;
      tail = tail.slice(part.length);
    }
    const num = tail.replace(/番地?の?|号|[‐−ー]/g, "-").replace(/-$/, "");
    if (/^\d+(-\d+){0,2}$/.test(num)) matches.push({ town, num });
  }
  if (matches.length !== 1) fail("place");
  const { town, num } = matches[0];
  for (const kind of ["住居表示", "地番"]) {
    const range = town.csv_ranges?.[kind];
    if (!range) continue;
    const { start, length } = range;
    if (
      !Number.isSafeInteger(start) ||
      start < 0 ||
      !Number.isSafeInteger(length) ||
      length < 1 ||
      length > 4000000
    )
      continue;
    const csv = yield {url:url + "-" + encodeURIComponent(kind) + ".txt",range:{start,length}};
    const rows = csv.split(/\r?\n/);
    if (!rows[0].startsWith(kind + ",")) fail("place");
    const points = new Set();
    for (const row of rows.slice(2)) {
      const [n1, n2, n3, lng, lat] = row.split(",");
      if ([n1, n2, n3].filter(Boolean).join("-") !== num) continue;
      const v = point(+lat, +lng);
      if (v) points.add(v);
    }
    if (points.size === 1) return [...points][0];
    if (points.size > 1) fail("place");
  }
  fail("place");
}

// Both clients drive the same iterator. Only the native transport and storage differ.
function* resolve(p) {
  if (!p) fail('place');
  if (p.type==='point') return p.word;
  if (p.type==='address') return yield* address(p.word);
  const res=yield {url:transit+'places/suggest?q='+encodeURIComponent(p.word)+'&limit=10'};
  const matches=(res.places||[]).filter(x=>x.source==='transit' && x.kind==='station' &&
    norm(x.name).replace(/駅$/,'')===p.word.slice(0,-1));
  if (!matches.length || !matches.every(x=>Math.hypot((matches[0].lat-x.lat)*111000,
    (matches[0].lon-x.lon)*91000)<500)) fail('place');
  const result=point(matches[0].lat,matches[0].lon);
  if(!result) fail('place');
  return result;
}
function* journey(q) {
  const from=yield* resolve(place(q.start)), to=yield* resolve(place(q.goal));
  if(from===to)return {minutes:0};
  const date=jst(q.at);
  const params={from,to,type:q.before?'arrival':'departure',date:date.slice(0,10).replaceAll('-',''),
    time:date.slice(11,19),numItineraries:'5'};
  const query=Object.entries(params).map(([k,v])=>k+'='+encodeURIComponent(v)).join('&');
  return routeResult(yield {url:transit+'plan?'+query},q.before,q.at);
}
function create(q){
  const it=journey(q);
  let raw=false;
  return text=>{
    const step=it.next(text===undefined ? undefined : raw ? text : JSON.parse(text));
    raw=!!step.value.range;
    return step.value;
  };
}
function project(rows,state){
  const settings=Object.fromEntries(Object.entries(state.venues||{}));
  const visits=rows.map(e=>({...e,src:0,location:settings[e.id]??e.location??''}))
    .sort((a,b)=>a.from-b.from);
  const cache=state.legs||{}, blocks=[];
  const known={};
  for(const row of visits)for(const before of [true,false]){
    const saved=cache[JSON.stringify([row.id,before])];
    const key=legKey(row,before);
    if(key && saved?.minutes>0)known[key]=saved;
  }
  for(const b of travelBlocks(visits,{},known)){
    const source=b.source, before=b.direction==='before', id=source.id;
    if(!id || source.excludeBefore && before)continue;
    const key=JSON.stringify([id,before]);
    const prev=cache[key];
    const leg=b.routeKey && JSON.parse(b.routeKey);
    const q=leg && {start:leg.start??state.origin,goal:leg.goal??state.origin,at:leg.at,before};
    const signature=q?JSON.stringify([q.start,q.goal,q.at]):'';
    const changed=!!prev && prev.signature!==signature;
    const valid=Number.isInteger(prev?.minutes) && prev.minutes>=0 && prev.minutes<=720;
    if(valid && !changed && prev.minutes===0)continue;
    const minutes=valid && prev.minutes>0 ? prev.minutes : 30;
    const start=before ? source.from-minutes*60000 : source.to;
    const end=start+minutes*60000;
    if(visits.some(e=>isTrip(normalize(e.summary)) && overlaps(e,{from:start,to:end})))continue;
    const label=(b.direct?'次の会場へ':before?'行き':'帰り');
    const status=changed?'要更新':prev?.failed && valid?'前回値':valid?'経路':'仮';
    const conflict=visits.some(e=>e.id!==id && timed(e) && overlaps(e,{from:start,to:end}));
    const title='移動・'+label+' '+status+minutes+'分'+(conflict?'（重複）':'')+'　'+source.summary;
    const eligible=!!(q && state.enabled && place(q.start) && place(q.goal) &&
      q.at>=Date.now() && q.at<=Date.now()+366*86400000);
    blocks.push({id,key,before,start,end,title,minutes,signature,changed,eligible,
      auto:eligible && !prev,failed:!!prev?.failed,request:eligible?q:null});
  }
  return blocks;
}
return {project,create,valid:value=>!!place(value)};
})();
