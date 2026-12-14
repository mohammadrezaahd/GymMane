import 'dart:convert';
import 'dart:io';

import 'mcp_oauth.dart';
import 'mcp_training.dart';

const _versions=['2025-11-25','2025-06-18','2025-03-26'];
const _maxRequest=1024*1024;

class McpHttp {
  McpHttp(this.auth,this.accountTraining);
  final McpOAuth auth;
  final McpTraining? Function(String account) accountTraining;

  static bool reservedPath(String path) =>
      path=='/mcp' || path.startsWith('/mcp/') || path.startsWith('/oauth/') ||
      path=='/.well-known/oauth-authorization-server' ||
      path.startsWith('/.well-known/oauth-protected-resource');

  Json _error(Object? id,int code,String message) =>
    {'jsonrpc':'2.0','id':id,'error':{'code':code,'message':message}};
  Json _result(Object? id,Object result) => {'jsonrpc':'2.0','id':id,'result':result};
  Json _toolError(String message,{String? challenge}) => {
    'content':[{'type':'text','text':message}], 'isError':true,
    if(challenge!=null)'_meta':{'mcp/www_authenticate':[challenge]},
  };

  Future<bool> handle(HttpRequest req,String path) async {
    if(!reservedPath(path))return false;
    final res=req.response;
    if(path!='/mcp') {
      if(!await auth.handle(req,path))res.statusCode=404;
      return true;
    }
    res.headers.set('cache-control','no-store');
    final origin=req.headers.value('origin');
    if(origin!=null && origin!=auth.config.origin && origin!='https://chatgpt.com') {
      auth.json(res,{'error':'Forbidden origin'},status:403);return true;
    }
    if(req.method!='POST') {
      res.headers.set('allow','POST');
      res.statusCode=405;return true;
    }
    final version=req.headers.value('mcp-protocol-version');
    if(version!=null && !_versions.contains(version)) {
      auth.json(res,_error(null,-32600,'Unsupported protocol version.'),status:400);return true;
    }
    if(req.headers.contentType?.mimeType!='application/json') {
      auth.json(res,_error(null,-32600,'Expected application/json.'),status:415);return true;
    }
    if(req.contentLength>_maxRequest) {
      auth.json(res,_error(null,-32600,'Request too large.'),status:413);return true;
    }
    final bytes=<int>[];
    await for(final part in req) {
      if(bytes.length+part.length>_maxRequest) {
        auth.json(res,_error(null,-32600,'Request too large.'),status:413);return true;
      }
      bytes.addAll(part);
    }
    final Object? message;
    try { message=jsonDecode(utf8.decode(bytes)); }
    catch (_) {auth.json(res,_error(null,-32700,'Parse error.'),status:400);return true;}
    if(message is! Map<String,dynamic> || message['jsonrpc']!='2.0' || message['method'] is! String) {
      auth.json(res,_error(null,-32600,'Invalid request.'),status:400);return true;
    }
    final id=message['id'];
    if(!message.containsKey('id')) {
      // Notifications never execute tools or mutate data.
      res.statusCode=202;return true;
    }
    if(id is! String && id is! int) {
      auth.json(res,_error(null,-32600,'Invalid request identifier.'),status:400);return true;
    }
    final method=message['method'] as String;
    final params=message['params'];
    if(params!=null && params is! Map<String,dynamic>) {
      auth.json(res,_error(id,-32602,'Invalid params.'));return true;
    }
    final args=(params as Map<String,dynamic>?)??<String,dynamic>{};
    switch(method) {
      case 'initialize':
        final asked=args['protocolVersion'];
        auth.json(res,_result(id,{
          'protocolVersion':_versions.contains(asked)?asked:_versions.first,
          'capabilities':{'tools':{}},
          'serverInfo':{'name':'coahos-training','version':'0.1.0'},
          'instructions':'Read and edit only the authorized account. Search exercises before creating. '
            'Use returned revision for writes; re-read on conflicts. Loads are stored in kg. '
            'Never invent actual workout logs, weights or times. Ask the user for missing facts. '
            'A successful write is saved to the server; phone sync is a separate step.',
        }));return true;
      case 'ping':
        auth.json(res,_result(id,{}));return true;
      case 'tools/list':
        auth.json(res,_result(id,{'tools':trainingTools}));return true;
      case 'tools/call':
        final name=args['name'];
        final tool=trainingTools.where((t)=>t['name']==name).firstOrNull;
        if(tool==null) {
          auth.json(res,_error(id,-32602,'Unknown tool.'));return true;
        }
        final scope=isTrainingWrite(tool)?trainingWrite:trainingRead;
        final principal=auth.principal(req);
        if(principal==null || !principal.scopes.contains(scope)) {
          final challenge=auth.challenge(scope:scope,error:principal==null?'invalid_token':'insufficient_scope',
            description:'Connect your coahOS account and grant the required training scope.');
          auth.json(res,_result(id,_toolError('Authorization required.',challenge:challenge)));return true;
        }
        final training=accountTraining(principal.account);
        if(training==null) {
          auth.json(res,_result(id,_toolError('Authorized account is unavailable.')));return true;
        }
        final input=args['arguments']??<String,dynamic>{};
        if(input is! Map<String,dynamic>) {
          auth.json(res,_error(id,-32602,'Invalid tool arguments.'));return true;
        }
        try {
          final data=await training.call(name as String,input);
          auth.json(res,_result(id,{'structuredContent':data,
            'content':[{'type':'text','text':jsonEncode(data)}]}));
        } on TrainingError catch(e) {
          auth.json(res,_result(id,_toolError(e.message)));
        } on FormatException catch(_) {
          auth.json(res,_result(id,_toolError('Invalid data format. No change was applied.')));
        } catch(_) {
          // No internal paths, account credentials or private state in the error.
          auth.json(res,_result(id,_toolError('Unable to complete operation. Re-read state before retrying.')));
        }
        return true;
      default:
        auth.json(res,_error(id,-32601,'Method not found.'));return true;
    }
  }
}
