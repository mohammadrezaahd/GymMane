import { get, put, BlobPreconditionFailedError } from '@vercel/blob';
export class Fault extends Error {
  constructor(status, message, code='invalid_request') { super(message); this.status=status; this.code=code; }
}
export const conflict = () => new Fault(409,'The cloud data changed. Read the current revision before retrying.','conflict');
export const MAX_STATE = 3*1024*1024;
export const plain = v => v!==null && typeof v==='object' && !Array.isArray(v);
export function createBlobStore() {
  return {
    async read(path) {
      // Private consistent reads are mandatory for revocation and revision checks.
      const r=await get(path,{access:'private',useCache:false});
      if(!r) return null;
      if(r.statusCode!==200 || !r.stream || !r.blob.etag) throw new Error('Storage read failed');
      const value=JSON.parse(await new Response(r.stream).text());
      return {value,etag:r.blob.etag};
    },
    async write(path,value,previous) {
      const body=JSON.stringify(value);
      if(Buffer.byteLength(body)>MAX_STATE+65536) throw new Fault(413,'Cloud data is over the current size limit.');
      try {
        await put(path,body,{access:'private',contentType:'application/json',addRandomSuffix:false,
          allowOverwrite:previous!==null, ...(previous ? {ifMatch:previous.etag} : {})});
      } catch(e) {
        if(e instanceof BlobPreconditionFailedError) throw conflict();
        // SDK versions differ in the error returned for create-only collisions.
        // Never retry on an unknown write outcome unless the ETag changed.
        const current=await this.read(path).catch(()=>null);
        if(current && (!previous || current.etag!==previous.etag)) throw conflict();
        throw e;
      }
    },
  };
}
export async function change(store,path,updater) {
  for(let n=0;n<4;n++){
    const prev=await store.read(path);
    const next=await updater(prev?.value??null);
    if(next===undefined) return prev?.value??null;
    try{await store.write(path,next,prev); return next;}catch(e){if(e.status!==409||n===3)throw e;}
  }
  throw conflict();
}
