import { createBlobStore } from '../lib/storage.js';
import { createAuth } from '../lib/auth.js';
import { createService } from '../lib/service.js';
import { nativeEngine,toolList } from '../lib/engine.js';
const origins={legacy:'https://coahos-mcp.vercel.app',unified:'https://gymmane-preview.vercel.app'};
const handlers=new Map();
export default async function (req,res){
  const url=new URL(req.url??'/',origins.legacy);
  const surface=(url.searchParams.get('surface')??req.query?.surface)==='unified'?'unified':'legacy';
  if(!handlers.has(surface)){
    const secret=process.env.BLOB_READ_WRITE_TOKEN;
    if(!secret){res.statusCode=503;res.setHeader('content-type','application/json');return res.end('{"error":"Private storage is not configured"}');}
    const store=createBlobStore(),origin=origins[surface],web=surface==='unified';
    const auth=createAuth(store,{origin,secret,web});
    handlers.set(surface,createService({store,auth,engine:nativeEngine,tools:toolList,origin,web}));
  }
  return handlers.get(surface)(req,res);
}
