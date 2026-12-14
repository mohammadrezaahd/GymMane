import 'dart:convert';
import 'dart:io';

import 'package:gymmane_server/src/mcp_training.dart';
import 'package:gymmane_server/src/state_store.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  late StateStore store;
  late McpTraining training;
  late int changed;

  Future<Json> call(String name, [Json args = const {}]) => training.call(name, args);
  Future<Json> write(String name, Json args) =>
      call(name, {'expected_revision': store.current.rev, ...args});
  Json state() => jsonDecode(store.current.text!) as Json;
  final actualDate = '2026-11-11T18:45:00.000';

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('coahos-mcp-training-');
    store = StateStore(tmp.path);
    await store.open();
    await store.write(jsonEncode({
      'onboarded': true, 'units':'kg',
      'custom': [], 'routines': [
        {'id':'r-original','n':'Original','ex':['EIeI8Vf'],
          'p':{'EIeI8Vf':[{'r':8,'w':40}]}}
      ],
      'weeklyPlan':{'1':'r-original'}, 'planExtras':{}, 'multiPlan':false,
      'sessions':[], 'notes':[{'id':'private-note','n':'unrelated'}],
      'bodyweight':[{'d':'2026-11-10T00:00:00.000','kg':70}],
    }));
    changed = 0;
    training = McpTraining(store,onChanged:()=>changed++,
      clock:()=>DateTime(2026,12,14,12));
  });

  tearDown(() async { await tmp.delete(recursive:true); });

  test('catalog and native exercise, repeat routine, saved program and activation', () async {
    final catalog = await call('list_exercises',{'query':'Barbell Bench Press'});
    expect((catalog['exercises'] as List).any((x)=>x['id']=='EIeI8Vf'),isTrue);
    expect((await call('list_exercises'))['total'],515);
    final created = await write('create_equipment',{'name':'MC ball'});
    expect(created['equipment'],'MC ball');
    final exercise = (await write('create_exercise',{'exercise':{
      'n':'MCP Test Medicine Ball Throw','p':'shoulders','e':'MC ball',
      's':['abdomen'],'ty':'strength',
    }}))['exercise'] as Json;
    final id = exercise['id'] as String;
    final routine = (await write('create_routine',{'routine':{
      'n':'Test Contrast','ex':[id,'EIeI8Vf',id+'#2'],
      'p':{id:[{'r':8,'w':3,'eq':'MC ball','em':2}],
        'EIeI8Vf':[{'r':5,'w':40}],id+'#2':[{'r':6,'w':4}]},
      'eg':[{'id':'g1','n':'Contrast','ex':[id,'EIeI8Vf'],'r':3}],
      'sec':{id:'Warmup'},'r':{id:30},
    }}))['routine'] as Json;
    final rid = routine['id'] as String;
    final program = (await write('create_program',{'program':{
      'n':'Test Strength','w':{'1':rid,'3':'r-original'},'x':{'1':['r-original']},'m':true,
    }}))['program'] as Json;
    final pid = program['id'] as String;
    expect(state()['weeklyPlan'],{'1':'r-original'});
    final activated = await write('activate_program',{'id':pid});
    expect(activated['preserved_previous_program_id'],isNotNull);
    expect(state()['weeklyPlan'],{'1':rid,'3':'r-original'});
    expect(state()['planExtras'],{'1':['r-original']});
    expect(state()['planId'],pid);
    await write('update_program',{'id':pid,'patch':{'n':'Strength revised','w':{'1':rid,'5':'r-original'}}});
    expect(state()['weeklyPlan'],{'1':rid,'5':'r-original'});
    await write('update_routine',{'id':rid,'patch':{'n':'Contrast revised'}});
    expect((await call('get_routine',{'id':rid}))['routine']['eg'],routine['eg']);
    await write('update_exercise',{'id':id,'patch':{'n':'MCP Test Throw revised'}});
    expect((await call('get_exercise',{'id':id}))['exercise']['n'],'MCP Test Throw revised');
    expect(state()['notes'],[{'id':'private-note','n':'unrelated'}]);
    expect(changed,8);
  });

  test('invalid muscle, duplicate name, nonexistent exercise and overlapping groups do not write', () async {
    final before=store.current.text;
    final revision=store.current.rev;
    await expectLater(write('create_exercise',{'exercise':{
      'n':'Invalid','p':'core','e':'Other',
    }}),throwsA(isA<TrainingError>()));
    await expectLater(write('create_exercise',{'exercise':{
      'n':'Barbell Bench Press','p':'chest','e':'Barbell',
    }}),throwsA(isA<TrainingError>()));
    await expectLater(write('create_routine',{'routine':{
      'n':'Missing exercise','ex':['not-real'],
    }}),throwsA(isA<TrainingError>()));
    await expectLater(write('create_routine',{'routine':{
      'n':'Overlap','ex':['EIeI8Vf','EIeI8Vf#2'],
      'eg':[
        {'id':'g1','r':2,'ex':['EIeI8Vf','EIeI8Vf#2']},
        {'id':'g2','r':2,'ex':['EIeI8Vf#2']},
      ],
    }}),throwsA(isA<TrainingError>()));
    await expectLater(write('create_program',{'program':{
      'n':'Bad day','w':{'0':'r-original'},
    }}),throwsA(isA<TrainingError>()));
    expect(store.current.rev,revision);
    expect(store.current.text,before);
    expect(changed,0);
  });

  test('concurrent writes are compare-and-swap protected', () async {
    final rev=store.current.rev;
    Future<Object> one(String name) async {
      try { return await call('create_equipment',{'expected_revision':rev,'name':name}); }
      catch(e) { return e; }
    }
    final result=await Future.wait([one('Equipment A'),one('Equipment B')]);
    expect(result.whereType<Json>().length,1);
    expect(result.whereType<TrainingError>().length,1);
    expect(store.current.rev,rev+1);
    expect((state()['customGear'] as List).length,1);
    expect(changed,1);
    final reopened=StateStore(tmp.path);
    await reopened.open();
    expect(reopened.current.text,store.current.text);
  });

  test('historical manual logging, exact native data, duplicate prevention and report', () async {
    final entry={
      'd':actualDate,'dur':1800,'n':'Actual history','r':'r-original',
      'ex':[{'id':'EIeI8Vf','s':[
        {'r':5,'w':40,'eq':'Great bar, plate'},
        {'r':8,'w':10,'eq':'DB','em':2},
        {'r':10,'w':5,'k':1},
      ]}],
    };
    final created=await write('log_workout',{'workout':entry});
    expect(created['workout']['d'],actualDate);
    expect(created['workout']['ex'][0]['n'],'Barbell Bench Press');
    expect(created['workout']['ex'][0]['s'][1]['em'],2);
    final report=await call('training_summary',{'from':'2026-11-01','to':'2026-11-30'});
    expect(report['sessions'],1);
    expect(report['working_sets'],2);
    expect(report['external_volume_kg'],360);
    expect((await call('exercise_history',{'id':'EIeI8Vf'}))['total'],1);
    final record=await call('personal_records');
    expect(record['records'][0]['weight_kg'],40);
    final weights=await call('body_weight',{'from':'2026-11-01'});
    expect(weights['entries'][0]['kg'],70);
    final before=store.current.rev;
    await expectLater(write('log_workout',{'workout':entry}),throwsA(isA<TrainingError>()));
    await expectLater(write('log_workout',{'workout':{
      ...entry,'d':'2027-01-01T10:00:00.000',
    }}),throwsA(isA<TrainingError>()));
    await expectLater(write('log_workout',{'workout':{
      ...entry,'d':'2026-02-31T10:00:00.000',
    }}),throwsA(isA<TrainingError>()));
    expect(store.current.rev,before);
    await write('update_workout',{'ended_at':actualDate,'patch':{'dur':2100,'n':'Actual revised'}});
    final saved=(await call('get_workout',{'ended_at':actualDate}))['workout'];
    expect(saved['dur'],2100);
    expect(saved['ex'],created['workout']['ex']);
    expect(state()['notes'],[{'id':'private-note','n':'unrelated'}]);
  });

  test('date-only historical routine log expands groups and preserves original targets on edit', () async {
    final exercises = (await call('list_exercises',{'query':'Running'}))['exercises'] as List;
    expect(exercises,isNotEmpty);
    final exercise = (await write('create_exercise',{'exercise':{
      'n':'MCP Test Side Movement','p':'quads','e':'Dumbbell',
    }}))['exercise'] as Json;
    final id = exercise['id'] as String;
    final routine = (await write('create_routine',{'routine':{
      'n':'Historical plan','ex':[id,'EIeI8Vf'],
      'p':{id:[{'r':8,'w':10,'eq':'DB','em':1,'k':1},{'r':10,'w':15,'eq':'DB','em':1}],
        'EIeI8Vf':[{'r':5,'w':50}]},
      'eg':[{'id':'g','n':'Repeat','ex':[id,'EIeI8Vf'],'r':2}],
      'sec':{id:'Strength'},'notes':{id:'Both sides'},
    }}))['routine'] as Json;
    final rid = routine['id'] as String;
    final targets = (await call('get_routine_targets',{'id':rid}))['targets'] as List;
    expect(targets.length,5);
    expect(targets.map((t)=>t['id']).toList(),[id,id,'EIeI8Vf',id,'EIeI8Vf']);
    expect(targets.map((t)=>t['round']).toList(),[1,1,1,2,2]);
    final input={'id':rid,'day':'2026-10-12','minutes':55,
      'actuals':[{'i':0,'r':8,'rr':7,'w':10},{'i':1,'r':9,'rr':8,'w':14},
        {'i':2,'r':5,'w':45}], 'skipped':[3], 'note':'Confirmed by user'};
    final logged = await write('log_routine_workout',input);
    final workout = logged['workout'] as Json;
    expect(logged['timestamp_is_sort_anchor'],isTrue);
    expect(workout['rlg']['day'],'2026-10-12T00:00:00.000');
    expect(workout['rlg']['missed'].map((m)=>m['skipped']).toList(),[true,false]);
    expect(workout['ex'][0]['s'][1]['r'],8);
    expect(workout['ex'][0]['s'][1]['rl'],9);
    expect(workout['ex'][0]['s'][1]['eq'],'DB');
    expect(workout['ex'][0]['s'][1]['lt']['plan']['w'],15);
    expect((await call('training_summary',{'from':'2026-10-12','to':'2026-10-12'}))['external_volume_kg'],463);
    final before=store.current.text;
    await expectLater(write('log_routine_workout',{...input,'actuals':[{'i':1,'r':8,'w':12}]}),throwsA(isA<TrainingError>()));
    await expectLater(write('log_routine_workout',{...input,'day':'2027-01-01'}),throwsA(isA<TrainingError>()));
    await expectLater(write('log_routine_workout',{...input,'skipped':[1]}),throwsA(isA<TrainingError>()));
    expect(store.current.text,before);
    await write('update_routine',{'id':rid,'patch':{'n':'New plan','p':{
      id:[{'r':3,'w':99}], 'EIeI8Vf':[{'r':10,'w':80}],
    }}});
    final updated = await write('update_routine_workout',{'ended_at':workout['d'],
      'actuals':[{'i':1,'r':10,'rr':9,'w':15},{'i':2,'r':6,'w':46}], 'skipped':[3]});
    final revised=updated['workout'];
    expect(revised['d'],workout['d']);
    expect(revised['n'],'Historical plan');
    expect(revised['dur'],3300);
    expect(revised['rlg']['note'],'Confirmed by user');
    expect(revised['ex'][0]['s'][0]['lt']['plan']['w'],15);
    expect(revised['ex'][0]['s'][0]['lt']['note'],'Both sides');
    expect((await call('list_workouts'))['workouts'][0]['workout_day'],'2026-10-12');
    expect((await call('get_workout',{'ended_at':workout['d']}))['timestamp_is_sort_anchor'],isTrue);
    expect(state()['sessions'].length,1);
  });

  test('date-only timed target needs actual seconds, never planned time', () async {
    final routine = (await write('create_routine',{'routine':{
      'n':'Time','ex':['wall-sit'],'p':{'wall-sit':[{'t':45,'w':0}]},
    }}))['routine'] as Json;
    final id=routine['id'] as String;
    final targets=(await call('get_routine_targets',{'id':id}))['targets'] as List;
    expect(targets.single['timed'],isTrue);
    await expectLater(write('log_routine_workout',{'id':id,'day':'2026-10-12',
      'actuals':[{'i':0,'w':0}]}),throwsA(isA<TrainingError>()));
    final logged=await write('log_routine_workout',{'id':id,'day':'2026-10-12',
      'actuals':[{'i':0,'w':0,'t':31}]});
    expect(logged['workout']['ex'][0]['s'][0]['t'],31);
    expect(logged['workout']['ex'][0]['s'][0]['lt']['plan']['t'],45);
  });

  test('reject writes while a native workout is in progress', () async {
    final next=state()..['activeRoutine']={'id':'r-original'};
    await store.write(jsonEncode(next),baseRev:store.current.rev);
    await expectLater(write('create_equipment',{'name':'New'}),throwsA(isA<TrainingError>()));
    expect(state()['activeRoutine'],{'id':'r-original'});
  });
}
