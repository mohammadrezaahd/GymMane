import { createBlobStore } from '../lib/storage.js';
import { createAuth } from '../lib/auth.js';
import { createService } from '../lib/service.js';
import { nativeEngine,toolList } from '../lib/engine.js';
const origin='https://coahos-mcp.vercel.app';
let handler;
export default async function (req,res){
  if(!handler){
    const store=createBlobStore();
    const secret=process.env.BLOB_READ_WRITE_TOKEN;
    if(!secret){res.statusCode=503;res.setHeader('content-type','application/json');return res.end('{"error":"Private storage is not configured"}');}
    const auth=createAuth(store,{origin,secret});
    handler=createService({store,auth,engine:nativeEngine,tools:toolList,origin});
  }
  return handler(req,res);
}
