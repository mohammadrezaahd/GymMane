// Stateless subprocess bridge to the reviewed native training engine.
// Each invocation uses a fresh directory, never a shared local database.
import 'dart:convert';
import 'dart:io';
import 'mcp_training.dart';
import 'mcp_catalog.g.dart';
import 'routine_validation.dart';
import 'state_store.dart';

Never fail(String message) => throw TrainingError(message);
Json object(Object? value, String field) {
  if (value is! Map<String,dynamic>) fail('Invalid '+field);
  return value;
}
List<dynamic> list(Object? value, String field, int max) {
  if (value is! List || value.length>max) fail('Invalid '+field);
  return value;
}
String id(Object? value, String field) {
  if(value is! String || value.trim().isEmpty || value.length>300) fail('Invalid '+field);
  return value;
}
void validateState(Json s, {bool web = false}) {
  if(s['coahos']=='routine-bundle') fail('This is a routine bundle, not a full native JSON backup.');
  if(!s.containsKey('routines') || !s.containsKey('sessions') || !s.containsKey('custom')) {
    fail('Select a full native coahOS JSON backup containing routines, sessions and custom exercises.');
  }
  if(!web && (s['live']!=null || s['activeRoutine']!=null)) fail('Finish or discard the active workout before transferring a backup.');
  final exercises = <String>{for(final e in mcpCatalog) e['id'] as String};
  final custom = <String>{};
  for(final value in list(s['custom'],'custom',10000)) {
    final e=object(value,'custom exercise');
    final key=id(e['id'],'exercise ID');
    if(!custom.add(key) || exercises.contains(key)) fail('Duplicate custom exercise ID.');
    id(e['n'],'exercise name'); id(e['p'],'primary muscle');
    exercises.add(key);
  }
  final routines=<String>{};
  for(final value in list(s['routines'],'routines',5000)) {
    final r=object(value,'routine');
    if(!routines.add(id(r['id'],'routine ID'))) fail('Duplicate routine ID.');
    if(!(web && r['ex'] is List && (r['ex'] as List).isEmpty)){
      try { validateRoutineJson(r); } on FormatException catch(e) {fail(e.message);}
    } else {
      id(r['n'],'routine name');
    }
    for(final slot in r['ex'] as List) {
      if(!exercises.contains((slot as String).split('#').first)) fail('Routine contains an unknown exercise: '+slot);
    }
  }
  for(final value in list(s['sessions'],'sessions',50000)) {
    final w=object(value,'workout');
    final date=w['d'];
    if(date is! String || DateTime.tryParse(date)==null) fail('Invalid workout date.');
    if(w['dur']!=null && (w['dur'] is! num || !(w['dur'] as num).isFinite)) fail('Invalid workout duration.');
    for(final item in list(w['ex'],'workout exercises',5000)) {
      final e=object(item,'logged exercise'); id(e['id'],'logged exercise ID'); id(e['n'],'logged exercise name'); id(e['p'],'logged muscle');
      for(final raw in list(e['s'],'logged sets',5000)) {
        final set=object(raw,'logged set');
        if(set['r'] is! num || set['w'] is! num || !(set['r'] as num).isFinite || !(set['w'] as num).isFinite) fail('Invalid logged set.');
      }
    }
  }
  for(final key in ['savedPlans','bodyweight','customGear']) {
    if(s.containsKey(key)) list(s[key],key,50000);
  }
  for(final key in ['weeklyPlan','planExtras']) {
    if(s.containsKey(key)) object(s[key],key);
  }
}

Future<void> main(List<String> args) async {
  if(args.length==1 && args[0]=='tools') {
    stdout.write(jsonEncode(trainingTools)); return;
  }
  Directory? tmp;
  try {
    final input=object(jsonDecode(await utf8.decoder.bind(stdin).join()),'request');
    final state=object(input['state'],'state');
    if(input['op']=='validate' || input['op']=='validate-web') {
      validateState(state,web:input['op']=='validate-web'); stdout.write(jsonEncode({'ok':true})); return;
    }
    final rev=input['revision'];
    if(rev is! int || rev<1) fail('Invalid revision.');
    final name=id(input['name'],'tool name');
    final tool=trainingTools.where((t)=>t['name']==name).firstOrNull;
    if(tool==null) fail('Unknown tool.');
    tmp=await Directory.systemTemp.createTemp('coahos-cloud-');
    await File('${tmp.path}/state.json').writeAsString(jsonEncode(state));
    await File('${tmp.path}/state.meta.json').writeAsString(jsonEncode({'rev':rev,'source':'cloud'}));
    final store=StateStore(tmp.path);
    await store.open();
    final result=await McpTraining(store).call(name,object(input['arguments'],'tool arguments'));
    stdout.write(jsonEncode({'ok':true,'result':result,
      if(isTrainingWrite(tool))'state':jsonDecode(store.current.text!),
      'revision':store.current.rev}));
  } on TrainingError catch(e) {
    stdout.write(jsonEncode({'ok':false,'error':e.message}));
  } on FormatException catch(_) {
    stdout.write(jsonEncode({'ok':false,'error':'Invalid native data format.'}));
  } catch(_) {
    stdout.write(jsonEncode({'ok':false,'error':'The native operation failed. No cloud state was changed.'}));
  } finally {
    if(tmp!=null) await tmp.delete(recursive:true);
  }
}
