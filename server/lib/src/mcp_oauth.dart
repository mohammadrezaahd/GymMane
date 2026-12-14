import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'mcp_training.dart';

class McpOAuthConfig {
  McpOAuthConfig({required this.origin, required this.clientId,
    required this.redirectUri, this.clientSecret}) {
    final uri = Uri.tryParse(origin);
    final redirect = Uri.tryParse(redirectUri);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty ||
        uri.path.isNotEmpty || uri.hasQuery || uri.hasFragment || uri.userInfo.isNotEmpty ||
        redirect == null || redirect.scheme != 'https' || redirect.host.isEmpty ||
        redirect.hasFragment || redirect.userInfo.isNotEmpty ||
        clientId.isEmpty || clientId.length > 200 ||
        (clientSecret != null && clientSecret!.length < 32)) {
      throw const FormatException('MCP requires an HTTPS origin without a path, exact HTTPS callback, and valid client credentials.');
    }
  }

  final String origin;
  final String clientId;
  final String redirectUri;
  final String? clientSecret;
  String get resource => origin + '/mcp';
  String get metadata => origin + '/.well-known/oauth-protected-resource/mcp';

  static McpOAuthConfig? fromEnvironment(Map<String,String> env) {
    final origin = env['COAHOS_MCP_ORIGIN']?.trim();
    if (origin == null || origin.isEmpty) return null;
    return McpOAuthConfig(origin: origin,
      clientId: env['COAHOS_MCP_CLIENT_ID']?.trim() ?? 'coahos-chatgpt',
      redirectUri: env['COAHOS_MCP_REDIRECT_URI']?.trim() ??
        'https://chatgpt.com/connector_platform_oauth_redirect',
      clientSecret: env['COAHOS_MCP_CLIENT_SECRET']);
  }
}

class McpPrincipal {
  const McpPrincipal(this.account, this.scopes, this.family, this.expiry);
  final String account;
  final Set<String> scopes;
  final String family;
  final DateTime expiry;
}

class _Authorization {
  const _Authorization(this.challenge, this.state, this.scopes, this.expiry);
  final String challenge;
  final String state;
  final Set<String> scopes;
  final DateTime expiry;
}

class _Code {
  const _Code(this.authorization, this.account, this.expiry);
  final _Authorization authorization;
  final String account;
  final DateTime expiry;
}

String _random() {
  final random = Random.secure();
  return base64Url.encode(List.generate(32, (_) => random.nextInt(256))).replaceAll('=', '');
}
String _digest(String raw) => sha256.convert(utf8.encode(raw)).toString();
String _challenge(String verifier) =>
    base64Url.encode(sha256.convert(utf8.encode(verifier)).bytes).replaceAll('=', '');
bool _same(String a,String b) {
  final x = utf8.encode(a);
  final y = utf8.encode(b);
  var diff = x.length ^ y.length;
  for (var i = 0; i < x.length && i < y.length; i++) { diff |= x[i] ^ y[i]; }
  return diff == 0;
}
const _escape = HtmlEscape();
const _csrfCookie = '__Host-coahos-mcp-csrf';
const _allowedScopes = {trainingRead,trainingWrite};
final _pkce = RegExp(r'^[A-Za-z0-9._~-]{43,128}$');
final _shaChallenge = RegExp(r'^[A-Za-z0-9_-]{43}$');

/// Opt-in, single-instance authorization server for existing self-host spaces.
/// Opaque credentials are hashed in memory; restart revokes them. No open
/// registration, wildcard callback, browser cookie auth on the MCP resource,
/// arbitrary token audience, or token/account selection supplied by a tool.
class McpOAuth {
  McpOAuth(this.config, {required this.authenticate, DateTime Function()? clock})
      : clock = clock ?? DateTime.now;
  final McpOAuthConfig config;
  final bool Function(String account,String password) authenticate;
  final DateTime Function() clock;
  final _pending = <String,_Authorization>{};
  final _codes = <String,_Code>{};
  final _access = <String,McpPrincipal>{};
  final _refresh = <String,McpPrincipal>{};
  final _spentRefresh = <String,McpPrincipal>{};
  final _attempts = <String,List<DateTime>>{};
  static const _maxGrants = 2000;

  void _prune() {
    final now = clock();
    _pending.removeWhere((_,v)=>!v.expiry.isAfter(now));
    _codes.removeWhere((_,v)=>!v.expiry.isAfter(now));
    _access.removeWhere((_,v)=>!v.expiry.isAfter(now));
    _refresh.removeWhere((_,v)=>!v.expiry.isAfter(now));
    _spentRefresh.removeWhere((_,v)=>!v.expiry.isAfter(now));
    _attempts.removeWhere((_,v) {
      v.removeWhere((at)=>at.isBefore(now.subtract(const Duration(minutes:10))));
      return v.isEmpty;
    });
  }

  String challenge({String? scope,String? error,String? description}) =>
      'Bearer resource_metadata="' + config.metadata + '"' +
      (scope == null ? '' : ', scope="' + scope + '"') +
      (error == null ? '' : ', error="' + error + '"') +
      (description == null ? '' : ', error_description="' + description + '"');

  McpPrincipal? principal(HttpRequest req) {
    _prune();
    final header = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
    if (!header.startsWith('Bearer ') || header.length > 512) return null;
    return _access[_digest(header.substring(7))];
  }

  Map<String,dynamic> resourceMetadata() => {
    'resource':config.resource, 'authorization_servers':[config.origin],
    'scopes_supported':_allowedScopes.toList(), 'bearer_methods_supported':['header'],
  };
  Map<String,dynamic> authorizationMetadata() => {
    'issuer':config.origin, 'authorization_endpoint':config.origin+'/oauth/authorize',
    'token_endpoint':config.origin+'/oauth/token', 'revocation_endpoint':config.origin+'/oauth/revoke',
    'response_types_supported':['code'], 'grant_types_supported':['authorization_code','refresh_token'],
    'code_challenge_methods_supported':['S256'], 'scopes_supported':_allowedScopes.toList(),
    'token_endpoint_auth_methods_supported':config.clientSecret == null ? ['none'] : ['client_secret_post','client_secret_basic'],
    'revocation_endpoint_auth_methods_supported':config.clientSecret == null ? ['none'] : ['client_secret_post','client_secret_basic'],
    'authorization_response_iss_parameter_supported':true,
  };

  void json(HttpResponse res,Object body,{int status=200}) {
    res.statusCode=status;
    res.headers
      ..contentType=ContentType.json
      ..set('cache-control','no-store')
      ..set('pragma','no-cache');
    res.write(jsonEncode(body));
  }
  void _error(HttpResponse res,String code,{int status=400}) =>
    json(res,{'error':code},status:status);
  Future<Map<String,String>?> _form(HttpRequest req) async {
    if (req.headers.contentType?.mimeType != 'application/x-www-form-urlencoded') return null;
    final out=<int>[];
    await for(final part in req) {
      if(out.length+part.length>16384) return null;
      out.addAll(part);
    }
    try {
      final all=Uri.parse('https://form.invalid/?'+utf8.decode(out)).queryParametersAll;
      if(all.values.any((v)=>v.length!=1)) return null;
      return all.map((k,v)=>MapEntry(k,v.single));
    } catch (_) { return null; }
  }

  Future<bool> handle(HttpRequest req,String path) async {
    final res=req.response;
    if(path=='/.well-known/oauth-protected-resource' ||
       path=='/.well-known/oauth-protected-resource/mcp' ||
       path=='/.well-known/oauth-authorization-server') {
      if(req.method!='GET') {res.statusCode=405; return true;}
      json(res,path.endsWith('authorization-server')?authorizationMetadata():resourceMetadata());
      return true;
    }
    if(path=='/oauth/authorize') {
      if(req.method=='GET') { _begin(req); }
      else if(req.method=='POST') { await _consent(req); }
      else {res.statusCode=405;}
      return true;
    }
    if(path=='/oauth/token' || path=='/oauth/revoke') {
      if(req.method!='POST') {res.statusCode=405;return true;}
      final form=await _form(req);
      if(form==null) {_error(res,'invalid_request');return true;}
      if(!_client(req,form)) {_error(res,'invalid_client',status:401);return true;}
      if(path.endsWith('/revoke')) {_revoke(res,form);return true;}
      _token(res,form);
      return true;
    }
    return false;
  }

  void _begin(HttpRequest req) {
    _prune();
    final res=req.response;
    final query=req.uri.queryParametersAll;
    if(query.values.any((v)=>v.length!=1)) {_error(res,'invalid_request');return;}
    final q=req.uri.queryParameters;
    final challenge=q['code_challenge']??'';
    final state=q['state']??'';
    final scopes=(q['scope']??trainingRead).split(' ').where((s)=>s.isNotEmpty).toSet();
    if(q['client_id']!=config.clientId || q['redirect_uri']!=config.redirectUri ||
        q['response_type']!='code' || q['resource']!=config.resource ||
        q['code_challenge_method']!='S256' || !_shaChallenge.hasMatch(challenge) ||
        state.isEmpty || state.length>2048 || scopes.isEmpty || !scopes.every(_allowedScopes.contains)) {
      _error(res,'invalid_request');return;
    }
    if(_pending.length>=_maxGrants) {_error(res,'temporarily_unavailable',status:503);return;}
    final csrf=_random();
    _pending[_digest(csrf)]=_Authorization(challenge,state,scopes,clock().add(const Duration(minutes:5)));
    res.headers
      ..contentType=ContentType.html
      ..set('cache-control','no-store')
      ..set('content-security-policy',"default-src 'none'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'")
      ..add('set-cookie',_csrfCookie+'='+csrf+'; Secure; HttpOnly; SameSite=Lax; Path=/; Max-Age=300');
    final grants=[if(scopes.contains(trainingRead)) 'Read your training data',
      if(scopes.contains(trainingWrite)) 'Create and edit your exercises, routines, programs and workout logs'];
    res.write('<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
      '<title>Connect coahOS</title><h1>Connect coahOS to ChatGPT</h1>'
      '<p>This connection requests:</p><ul>'+grants.map((s)=>'<li>'+_escape.convert(s)+'</li>').join()+
      '</ul><form action="/oauth/authorize" method="post"><input type="hidden" name="csrf" value="'+csrf+'">'
      '<p><label>coahOS account slug <input name="account" required autocomplete="username"></label></p>'
      '<p><label>Password <input type="password" name="password" required autocomplete="current-password"></label></p>'
      '<button name="decision" value="allow">Authorize connection</button>'
      '<button name="decision" value="deny" formnovalidate>Cancel</button></form></html>');
  }

  Future<void> _consent(HttpRequest req) async {
    _prune();
    final res=req.response;
    final form=await _form(req);
    if(form==null) {_error(res,'invalid_request');return;}
    final csrf=form['csrf']??'';
    final cookie=req.cookies.where((c)=>c.name==_csrfCookie).firstOrNull?.value??'';
    if(csrf.length!=43 || !_same(csrf,cookie)) {_error(res,'invalid_request');return;}
    final auth=_pending.remove(_digest(csrf));
    if(auth==null) {_error(res,'invalid_request');return;}
    res.headers.add('set-cookie',_csrfCookie+'=; Secure; HttpOnly; SameSite=Lax; Path=/; Max-Age=0');
    if(form['decision']=='deny') {
      _redirect(res,auth,{'error':'access_denied'});
      return;
    }
    if(form['decision']!='allow') {_error(res,'invalid_request');return;}
    final ip=req.connectionInfo?.remoteAddress.address??'unknown';
    if(!_attempts.containsKey(ip) && _attempts.length>=_maxGrants) {
      _error(res,'temporarily_unavailable',status:503);return;
    }
    final attempts=_attempts.putIfAbsent(ip,()=>[]);
    if(attempts.length>=30) {_error(res,'temporarily_unavailable',status:429);return;}
    final account=form['account']?.trim()??'';
    final password=form['password']??'';
    if(account.length>100 || password.length>1024 || !authenticate(account,password)) {
      attempts.add(clock());
      await Future<void>.delayed(const Duration(milliseconds:800));
      _error(res,'access_denied',status:401);return;
    }
    if(_codes.length>=_maxGrants) {_error(res,'temporarily_unavailable',status:503);return;}
    final code=_random();
    _codes[_digest(code)]=_Code(auth,account,clock().add(const Duration(minutes:2)));
    _redirect(res,auth,{'code':code});
  }
  void _redirect(HttpResponse res,_Authorization auth,Map<String,String> values) {
    final uri=Uri.parse(config.redirectUri);
    res.statusCode=303;
    res.headers
      ..set('cache-control','no-store')
      ..set(HttpHeaders.locationHeader,uri.replace(queryParameters:{
        ...uri.queryParameters,...values,'state':auth.state,'iss':config.origin,
      }).toString());
  }

  bool _client(HttpRequest req,Map<String,String> form) {
    var id=form['client_id']??'';
    var secret=form['client_secret'];
    final header=req.headers.value(HttpHeaders.authorizationHeader);
    if(header!=null) {
      if(!header.startsWith('Basic ') || form.containsKey('client_id') || secret!=null) return false;
      try {
        final decoded=utf8.decode(base64.decode(header.substring(6)));
        final split=decoded.indexOf(':');
        if(split<0)return false;
        id=Uri.decodeQueryComponent(decoded.substring(0,split));
        secret=Uri.decodeQueryComponent(decoded.substring(split+1));
      } catch (_) {return false;}
    }
    if(!_same(id,config.clientId))return false;
    return config.clientSecret==null ? secret==null : secret!=null && _same(secret,config.clientSecret!);
  }

  void _token(HttpResponse res,Map<String,String> form) {
    _prune();
    if(form['resource']!=config.resource) {_error(res,'invalid_target');return;}
    final grant=form['grant_type'];
    if(grant=='authorization_code') {
      final code=form['code']??'';
      final verifier=form['code_verifier']??'';
      final record=code.length==43?_codes[_digest(code)]:null;
      if(record==null || !_pkce.hasMatch(verifier) ||
          !_same(_challenge(verifier),record.authorization.challenge) ||
          form['redirect_uri']!=config.redirectUri) {_error(res,'invalid_grant');return;}
      if(_refresh.length>=_maxGrants || _access.length>=_maxGrants) {
        _error(res,'temporarily_unavailable',status:503);return;
      }
      _codes.remove(_digest(code));
      _issue(res,record.account,record.authorization.scopes,_random());
      return;
    }
    if(grant=='refresh_token') {
      final raw=form['refresh_token']??'';
      if(raw.length!=43) {_error(res,'invalid_grant');return;}
      final key=_digest(raw);
      final replay=_spentRefresh[key];
      if(replay!=null) {
        _revokeFamily(replay.family);
        _error(res,'invalid_grant');return;
      }
      final previous=_refresh[key];
      if(previous==null) {_error(res,'invalid_grant');return;}
      final requested=form['scope']==null ? previous.scopes :
          form['scope']!.split(' ').where((s)=>s.isNotEmpty).toSet();
      if(requested.isEmpty || !previous.scopes.containsAll(requested)) {_error(res,'invalid_scope');return;}
      if(_spentRefresh.length>=_maxGrants*4) {_error(res,'temporarily_unavailable',status:503);return;}
      _refresh.remove(key);
      _spentRefresh[key]=previous;
      _access.removeWhere((_,v)=>v.family==previous.family);
      _issue(res,previous.account,requested,previous.family,refreshExpiry:previous.expiry);
      return;
    }
    _error(res,'unsupported_grant_type');
  }
  void _issue(HttpResponse res,String account,Set<String> scopes,String family,{DateTime? refreshExpiry}) {
    final access=_random(),refresh=_random();
    final now=clock();
    _access[_digest(access)]=McpPrincipal(account,Set.unmodifiable(scopes),family,now.add(const Duration(hours:1)));
    _refresh[_digest(refresh)]=McpPrincipal(account,Set.unmodifiable(scopes),family,
        refreshExpiry??now.add(const Duration(days:30)));
    json(res,{'access_token':access,'token_type':'Bearer','expires_in':3600,
      'refresh_token':refresh,'scope':scopes.join(' ')});
  }
  void _revokeFamily(String family) {
    _access.removeWhere((_,v)=>v.family==family);
    _refresh.removeWhere((_,v)=>v.family==family);
  }
  void _revoke(HttpResponse res,Map<String,String> form) {
    final token=form['token']??'';
    if(token.length==43) {
      final key=_digest(token);
      final p=_access[key]??_refresh[key]??_spentRefresh[key];
      if(p!=null)_revokeFamily(p.family);
    }
    json(res,{});
  }
}
