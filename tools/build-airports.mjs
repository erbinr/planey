// Regenera airports.tsv a partir de airports.csv de OurAirports (dominio público).
// Uso: npm i geo-tz csv-parse && node build-airports.mjs airports.csv ../Packages/PlaneyCore/Sources/PlaneyCore/Resources/airports.tsv
import {parse} from 'csv-parse/sync';import {find} from 'geo-tz';import fs from 'fs';
const r=parse(fs.readFileSync(process.argv[2]),{columns:true});
const rank={large_airport:3,medium_airport:2,small_airport:1,seaplane_base:1};
const m=new Map();
for(const a of r){if(!/^[A-Z0-9]{3}$/.test(a.iata_code)||!rank[a.type])continue;
 const s=(a.scheduled_service==='yes'?10:0)+rank[a.type];
 if(s<2)continue; const o=m.get(a.iata_code); if(!o||s>o.s)m.set(a.iata_code,{s,a});}
const c=s=>(s||'').replace(/[\t\n]/g,' ').trim();
const out=[...m.values()].map(({a})=>[a.iata_code,c(a.icao_code||(/^[A-Z]{4}$/.test(a.ident)?a.ident:'')),c(a.name),c(a.municipality),a.iso_country,(+a.latitude_deg).toFixed(4),(+a.longitude_deg).toFixed(4),find(+a.latitude_deg,+a.longitude_deg)[0]].join('\t')).sort();
fs.writeFileSync(process.argv[3],out.join('\n')+'\n');console.log(out.length);
