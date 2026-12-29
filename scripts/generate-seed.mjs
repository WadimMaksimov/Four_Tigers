import {readFileSync,writeFileSync} from "node:fs";
const data=JSON.parse(readFileSync(new URL("./catalog.json",import.meta.url),"utf8"));
const quote=s=>"'"+s.replaceAll("'","''")+"'";
let sql="-- Standard catalog: 100 discussion topics and 200 missions (Four Tigers).\n-- Safe to seed a fresh database or re-run without duplicating matching active standard entries.\nbegin;\n";
for (const table of ["topics","missions"]){
 const values=data[table].map(({category,body})=>"("+quote(category)+","+quote(body)+")").join(",\n");
 sql+="insert into public."+table+" (category,body,custom,active)\nselect v.category,v.body,false,true from (values\n"+values+"\n) as v(category,body)\nwhere not exists(select 1 from public."+table+" t where t.active and not t.custom and t.category=v.category and t.body=v.body);\n";
}
sql+="commit;\n";
writeFileSync(new URL("../supabase/seed.sql",import.meta.url),sql);
console.log("Seed generated:",data.topics.length,"topics,",data.missions.length,"missions");
