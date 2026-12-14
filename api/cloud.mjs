// Fixed same-origin gateway. No user-controlled upstream host, no credentials
// stored in this project. Connect the SAME private Blob store and explicitly
// enable COAHOS_DIRECT_STORE=1 to finish the physical backend consolidation.
const origin='https://gymmane-preview.vercel.app';
const upstream='https://coahos-mcp.vercel.app/api/handler';
const exact={"/mcp":"mcp","/.well-known/oauth-protected-resource":"resource","/.well-known/oauth-protected-resource/mcp":"resource","/.well-known/oauth-authorization-server":"metadata","/oauth/authorize":"authorize","/oauth/token":"token","/oauth/revoke":"revoke","/health":"health","/account":"web/account","/login":"web/login","/signup":"web/signup","/logout":"web/logout","/api/cloud/session":"web/session","/api/state":"web/state","/api/rev":"web/rev","/api/info":"web/info","/api/sync/scan":"web/unsupported","/api/sync/export":"web/unsupported","/account/create":"account/create","/account/status":"account/status","/account/import":"account/import","/account/export":"account/export","/account/revoke":"account/revoke","/account/delete":"account/delete","/account/register":"account/register","/account/login":"account/login","/account/device-logout":"account/device-logout","/account/upgrade":"web/upgrade","/account/remove":"web/remove"};
const routes=new Set(Object.values(exact));
const oauthParams=new Set(['response_type','client_id','redirect_uri','resource','scope','state','code_challenge','code_challenge_method']);
const incoming=['authorization','cookie','origin','sec-fetch-site','content-type','accept','mcp-protocol-version','x-coahos-ui','x-coahos-account','x-gymmane-base-rev'];
const outgoing=['content-type','location','www-authenticate','content-disposition','content-security-policy','referrer-policy','x-gymmane-rev','x-gymmane-source','x-coahos-revision','allow'];
let direct;
function fail(res,status,message){res.statusCode=status;res.setHeader('content-type','application/json; charset=utf-8');res.setHeader('cache-control','private, no-store');res.end(JSON.stringify({error:'request_failed',error_description:message}));}
async function requestBody(req){
  if(req.method==='GET'||req.method==='HEAD')return undefined;
  const max=3*1024*1024+65536;
  if(Number(req.headers['content-length']??0)>max)throw Object.assign(Error('Body exceeds limit'),{status:413});
  let value=req.body;
  if(value===undefined){const chunks=[];let n=0;for await(const chunk of req){const b=Buffer.from(chunk);n+=b.length;if(n>max)throw Object.assign(Error('Body exceeds limit'),{status:413});chunks.push(b);}value=Buffer.concat(chunks);}
  if(value!==null&&typeof value==='object'&&!Buffer.isBuffer(value)){
    if(String(req.headers['content-type']??'').startsWith('application/x-www-form-urlencoded')){
      if(Object.values(value).some(v=>typeof v!=='string'))throw Object.assign(Error('Invalid form'),{status:400});
      value=new URLSearchParams(value).toString();
    }else value=JSON.stringify(value);
  }
  if(value===null)value='';
  if(Buffer.byteLength(value)>max)throw Object.assign(Error('Body exceeds limit'),{status:413});
  return value;
}
export default async function handle(req,res){
  res.setHeader('cache-control','private, no-store');res.setHeader('pragma','no-cache');
  try{
    if(String(req.headers.host??'').toLowerCase()!=='gymmane-preview.vercel.app')return fail(res,404,'Open the canonical coahOS web address.');
    const url=new URL(req.url??'/',origin);
    const route=exact[url.pathname]??(url.pathname.startsWith('/api/media/')?'web/unsupported':(url.searchParams.get('route')??req.query?.route));
    if(typeof route!=='string'||!routes.has(route))return fail(res,404,'Unknown endpoint.');
    if(process.env.COAHOS_DIRECT_STORE==='1'){
      if(!process.env.BLOB_READ_WRITE_TOKEN)return fail(res,503,'Private store is not connected.');
      if(!direct){
        const [{createBlobStore},{createAuth},{createService},{nativeEngine,toolList}]=await Promise.all([
          import('../cloud-mcp/lib/storage.js'),import('../cloud-mcp/lib/auth.js'),import('../cloud-mcp/lib/service.js'),import('../cloud-mcp/lib/engine.js')
        ]);
        const store=createBlobStore(),auth=createAuth(store,{origin,secret:process.env.BLOB_READ_WRITE_TOKEN,web:true});
        direct=createService({store,auth,engine:nativeEngine,tools:toolList,origin,web:true});
      }
      // Exact routes are already recognized by the shared service; Vercel
      // rewrite queries provide the internal route for the web-only endpoints.
      return direct(req,res);
    }
    const target=new URL(upstream);target.searchParams.set('surface','unified');target.searchParams.set('route',route);
    if(route==='authorize'&&req.method==='GET'){
      for(const name of oauthParams){
        const values=url.searchParams.getAll(name);
        if(values.length>1)return fail(res,400,'Duplicate authorization parameter.');
        const v=values[0]??req.query?.[name];
        if(v!==undefined){if(typeof v!=='string')return fail(res,400,'Invalid authorization parameter.');target.searchParams.set(name,v);}
      }
    }
    const headers=new Headers();
    for(const name of incoming)if(typeof req.headers[name]==='string')headers.set(name,req.headers[name]);
    const body=await requestBody(req);
    const response=await fetch(target,{method:req.method,headers,body,redirect:'manual',signal:AbortSignal.timeout(35000)});
    res.statusCode=response.status;
    for(const name of outgoing){const value=response.headers.get(name);if(value!==null)res.setHeader(name,value);}
    const cookies=response.headers.getSetCookie();if(cookies.length)res.setHeader('set-cookie',cookies);
    res.end(Buffer.from(await response.arrayBuffer()));
  }catch(e){if(e.status===413||e.status===400)return fail(res,e.status,'Invalid or oversized request.');return fail(res,503,'Cloud service could not complete this request. Re-read state before retrying.');}
}
