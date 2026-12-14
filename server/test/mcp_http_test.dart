import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:gymmane_server/gymmane_server.dart';
import 'package:gymmane_server/src/mcp_oauth.dart';
import 'package:test/test.dart';

const origin='https://coahos.example.test';
const resource=origin+'/mcp';
const callback='https://chatgpt.com/connector_platform_oauth_redirect';
const clientId='coahos-test';
const verifier='dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk';
const alicePass='synthetic-alice-password';
const bobPass='synthetic-bob-password';
String get codeChallenge => base64Url.encode(sha256.convert(utf8.encode(verifier)).bytes).replaceAll('=','');

typedef Response=({int status,String body,HttpHeaders headers});

void main() {
  late Directory tmp;
  late GymManeServer server;
  late HttpClient client;

  Future<Response> request(String method,String path,{String? body,Map<String,String> headers=const {}}) async {
    final req=await client.openUrl(method,Uri.parse('http://127.0.0.1:'+server.port.toString()+path));
    req.followRedirects=false;
    headers.forEach(req.headers.set);
    if(body!=null)req.write(body);
    final res=await req.close();
    return (status:res.statusCode,body:await utf8.decoder.bind(res).join(),headers:res.headers);
  }
  String form(Map<String,String> value)=>Uri(queryParameters:value).query;
  Map<String,dynamic> decoded(Response r)=>jsonDecode(r.body) as Map<String,dynamic>;
  Future<Response> postForm(String path,Map<String,String> data,{String? cookie})=>request('POST',path,
    body:form(data),headers:{'content-type':'application/x-www-form-urlencoded',if(cookie!=null)'cookie':cookie});
  Future<Response> rpc(String method,Map<String,dynamic> params,{String? token,Map<String,String> extra=const {}})=>
    request('POST','/mcp',body:jsonEncode({'jsonrpc':'2.0','id':1,'method':method,'params':params}),
      headers:{'content-type':'application/json','accept':'application/json, text/event-stream',
        if(token!=null)'authorization':'Bearer '+token,...extra});
  Future<Map<String,dynamic>> tool(String name,Map<String,dynamic> args,{String? token}) async {
    final res=await rpc('tools/call',{'name':name,'arguments':args},token:token);
    expect(res.status,200);
    return decoded(res)['result'] as Map<String,dynamic>;
  }
  Future<({String code, String cookie})> authorize(String account,String password,String scopes) async {
    final query=form({'response_type':'code','client_id':clientId,'redirect_uri':callback,
      'code_challenge':codeChallenge,'code_challenge_method':'S256','scope':scopes,
      'state':'client-state','resource':resource});
    final begin=await request('GET','/oauth/authorize?'+query);
    expect(begin.status,200);
    expect(begin.body,contains('Authorize connection'));
    final setCookie=begin.headers['set-cookie']!.single;
    final cookie=Cookie.fromSetCookieValue(setCookie);
    expect(cookie.secure,isTrue);
    expect(cookie.httpOnly,isTrue);
    final consent=await postForm('/oauth/authorize',{'csrf':cookie.value,'account':account,
      'password':password,'decision':'allow'},cookie:cookie.name+'='+cookie.value);
    expect(consent.status,303);
    final url=Uri.parse(consent.headers.value('location')!);
    expect(url.host,'chatgpt.com');
    expect(url.path,Uri.parse(callback).path);
    expect(url.queryParameters['state'],'client-state');
    expect(url.queryParameters['iss'],origin);
    return (code:url.queryParameters['code']!,cookie:cookie.name+'='+cookie.value);
  }
  Map<String,String> exchange(String code,{String v=verifier,String target=resource})=> {
    'client_id':clientId,'grant_type':'authorization_code','code':code,
    'redirect_uri':callback,'code_verifier':v,'resource':target,
  };
  Future<Map<String,dynamic>> tokens(String account,String password,String scopes) async {
    final grant=await authorize(account,password,scopes);
    final res=await postForm('/oauth/token',exchange(grant.code));
    expect(res.status,200);
    return decoded(res);
  }
  Future<GymManeServer> boot({bool enabled=true}) async {
    final web=Directory(tmp.path+'/web')..createSync(recursive:true);
    File(web.path+'/index.html').writeAsStringSync('<html>test only</html>');
    final s=GymManeServer(Config(port:0,host:'127.0.0.1',dataDir:tmp.path+'/state',
      webDir:web.path,syncDir:null,password:null,keepDays:3,
      people:Config.parsePeople('Alice:'+alicePass+',Bob:'+bobPass),
      mcp:enabled?McpOAuthConfig(origin:origin,clientId:clientId,redirectUri:callback):null));
    await s.start();
    for(final account in ['alice','bob']) {
      final space=s.spaceOf(account)!;
      await space.store.write(jsonEncode({
        'onboarded':true,'routines':[{'id':'r-'+account,'n':account+' private routine','ex':['EIeI8Vf']}],
        'sessions':[],'custom':[],
      }));
    }
    return s;
  }

  setUp(() async {
    tmp=await Directory.systemTemp.createTemp('coahos-mcp-http-');
    client=HttpClient();
    server=await boot();
  });
  tearDown(() async {
    client.close(force:true);
    await server.stop();
    await tmp.delete(recursive:true);
  });

  test('MCP disabled by default; no new unauthenticated route',()async {
    await server.stop();
    server=await boot(enabled:false);
    expect((await request('GET','/.well-known/oauth-protected-resource/mcp')).status,404);
    expect((await rpc('tools/list',{})).status,404);
  });

  test('metadata, discovery and anonymous tool list do not expose training data',()async {
    final md=decoded(await request('GET','/.well-known/oauth-protected-resource/mcp'));
    expect(md['resource'],resource);
    expect(md['authorization_servers'],[origin]);
    final auth=decoded(await request('GET','/.well-known/oauth-authorization-server'));
    expect(auth['code_challenge_methods_supported'],['S256']);
    expect(auth['authorization_response_iss_parameter_supported'],isTrue);
    final init=decoded(await rpc('initialize',{'protocolVersion':'2025-11-25'}));
    expect(init['result']['protocolVersion'],'2025-11-25');
    final list=await rpc('tools/list',{});
    expect(list.status,200);
    final tools=decoded(list)['result']['tools'] as List;
    expect(tools.length,24);
    expect(list.body,isNot(contains('alice private routine')));
    expect(list.body,isNot(contains(alicePass)));
    expect((await request('GET','/mcp')).status,405);
    expect((await rpc('tools/list',{},extra:{'origin':'https://evil.example'})).status,403);
    final noAuth=await tool('get_overview',{});
    expect(noAuth['isError'],isTrue);
    expect(noAuth['_meta']['mcp/www_authenticate'][0],contains('training:read'));
    final notification=await request('POST','/mcp',
      body:'{"jsonrpc":"2.0","method":"tools/call","params":{"name":"create_equipment"}}',
      headers:{'content-type':'application/json'});
    expect(notification.status,202);
    expect(server.spaceOf('alice')!.store.current.rev,1);
  });

  test('OAuth binds to one account and enforces read/write scopes',()async {
    final read=(await tokens('alice',alicePass,'training:read'))['access_token'] as String;
    final alice=await tool('list_routines',{},token:read);
    expect(alice['structuredContent']['routines'][0]['name'],'alice private routine');
    final forbidden=await tool('create_equipment',{'expected_revision':1,'name':'DB test'},token:read);
    expect(forbidden['isError'],isTrue);
    expect(forbidden['_meta']['mcp/www_authenticate'][0],contains('training:write'));
    final spoof=await tool('get_routine',{'id':'r-bob'},token:read);
    expect(spoof['isError'],isTrue);
    final bad=await tool('get_overview',{'account':'bob'},token:read);
    expect(bad['isError'],isTrue);
    final both=(await tokens('bob',bobPass,'training:read training:write'))['access_token'] as String;
    final write=await tool('create_equipment',{'expected_revision':1,'name':'MC ball'},token:both);
    expect(write['structuredContent']['revision'],2);
    expect(server.spaceOf('bob')!.store.current.text,contains('MC ball'));
    expect(server.spaceOf('alice')!.store.current.text,isNot(contains('MC ball')));
  });

  test('PKCE, resource and single-use code; refresh rotation, replay and revocation',()async {
    final grant=await authorize('alice',alicePass,'training:read');
    expect((await postForm('/oauth/token',exchange(grant.code,v:'x'*43))).status,400);
    expect((await postForm('/oauth/token',exchange(grant.code,target:'https://wrong.test/mcp'))).status,400);
    final res=await postForm('/oauth/token',exchange(grant.code));
    expect(res.status,200);
    final first=decoded(res);
    expect((await postForm('/oauth/token',exchange(grant.code))).status,400);
    final refresh={'client_id':clientId,'grant_type':'refresh_token',
      'refresh_token':first['refresh_token'] as String,'resource':resource};
    expect((await postForm('/oauth/token',{...refresh,'scope':'training:write'})).status,400);
    final rotated=await postForm('/oauth/token',refresh);
    expect(rotated.status,200);
    final second=decoded(rotated);
    expect(second['refresh_token'],isNot(first['refresh_token']));
    expect((await tool('get_overview',{},token:first['access_token'] as String))['isError'],isTrue);
    expect((await tool('get_overview',{},token:second['access_token'] as String))['structuredContent'],isNotNull);
    expect((await postForm('/oauth/token',refresh)).status,400);
    expect((await tool('get_overview',{},token:second['access_token'] as String))['isError'],isTrue);
    final fresh=await tokens('alice',alicePass,'training:read');
    expect((await postForm('/oauth/revoke',{'client_id':clientId,'token':fresh['refresh_token'] as String})).status,200);
    expect((await tool('get_overview',{},token:fresh['access_token'] as String))['isError'],isTrue);
  });

  test('unregistered redirect, incorrect resource, and missing CSRF are rejected',()async {
    final query={'response_type':'code','client_id':clientId,'redirect_uri':'https://evil.example/',
      'code_challenge':codeChallenge,'code_challenge_method':'S256','scope':'training:read',
      'state':'client-state','resource':resource};
    expect((await request('GET','/oauth/authorize?'+form(query))).status,400);
    expect((await request('GET','/oauth/authorize?'+form({...query,'redirect_uri':callback,'resource':'https://evil.example/mcp'}))).status,400);
    expect((await postForm('/oauth/authorize',{'csrf':'fake','account':'alice','password':alicePass,'decision':'allow'})).status,400);
  });
}
