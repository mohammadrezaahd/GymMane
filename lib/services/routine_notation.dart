import '../models/workout.dart';

/// The CoachOS-style routine notation is deliberately strict: ambiguous rows
/// must be corrected before any routine or library entry can be changed.
class RoutineNotation {
  const RoutineNotation(this.name, this.blocks);
  final String name;
  final List<NotationBlock> blocks;
}

class NotationBlock {
  const NotationBlock(this.section, this.rounds, this.moves);
  final String? section;
  final int? rounds;
  final List<NotationMove> moves;
}

class NotationMove {
  const NotationMove(this.name, this.set);
  final String name;
  final PlannedSet set;
}

RoutineNotation parseRoutineNotation(String source) {
  String name = '';
  String? section;
  var inside = false;
  final sections = <String>{};
  final blocks = <NotationBlock>[];
  final lines = source.split(RegExp(r'\r?\n'));
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.isEmpty || line == '-') continue;
    try {
      if (line.toLowerCase().startsWith('name:')) {
        if (name.isNotEmpty || blocks.isNotEmpty || inside) throw const FormatException('Name must appear once at the beginning');
        name = line.substring(5).trim();
        if (name.isEmpty) throw const FormatException('Enter a routine name');
      } else if (line == '[') {
        if (inside) throw const FormatException('Close the previous section first');
        inside = true;
        section = null;
      } else if (line == ']') {
        if (!inside || section == null) throw const FormatException('Unexpected section closing bracket');
        if (!blocks.any((block) => block.section == section)) throw const FormatException('Section is empty');
        inside = false;
        section = null;
      } else if (line.startsWith('#')) {
        if (!inside || section != null) throw const FormatException('A section title must follow [');
        section = line.substring(1).trim();
        if (section.isEmpty || !sections.add(section)) throw const FormatException('Section titles must be non-empty and unique');
      } else {
        if (inside && section == null) throw const FormatException('Add a #section title first');
        if (line.startsWith('(')) {
          final match = RegExp(r'^\((.+)\)\s*\*\s*(\d+)$').firstMatch(line);
          if (match == null) throw const FormatException('Use (exercise + exercise) * rounds');
          final rounds = int.parse(match[2]!);
          if (rounds < 1 || rounds > 50) throw const FormatException('Rounds must be between 1 and 50');
          final moves = _splitMoves(match[1]!).map(_parseMove).toList();
          blocks.add(NotationBlock(section, rounds, moves));
        } else {
          blocks.add(NotationBlock(section, null, [_parseMove(line)]));
        }
      }
    } on FormatException catch (error) {
      throw FormatException('Line ${i + 1}: ${error.message}');
    }
  }
  if (inside) throw const FormatException('Close the final section with ]');
  if (name.isEmpty) throw const FormatException('Start with Name: your routine');
  if (blocks.isEmpty) throw const FormatException('Add at least one exercise');
  return RoutineNotation(name, blocks);
}

List<String> _splitMoves(String text) {
  var start = 0;
  var inTag = false;
  final parts = <String>[];
  for (var i = 0; i < text.length; i++) {
    if (text[i] == '<') {
      if (inTag) throw const FormatException('Nested equipment tags are not supported');
      inTag = true;
    } else if (text[i] == '>') {
      if (!inTag) throw const FormatException('Unexpected >');
      inTag = false;
    } else if (text[i] == '+' && !inTag) {
      parts.add(text.substring(start, i).trim());
      start = i + 1;
    }
  }
  if (inTag) throw const FormatException('Close equipment tag with >');
  parts.add(text.substring(start).trim());
  return parts;
}

NotationMove _parseMove(String raw) {
  String? equipment;
  double? weight;
  var mode = ExecutionMode.normal;
  var hasEquipment = false;
  final tags = RegExp(r'<([^<>]+)>');
  final text = raw.replaceAllMapped(tags, (match) {
    final tag = match[1]!.trim();
    final lower = tag.toLowerCase();
    if (lower == 'each' || lower == 'pair') {
      if (mode != ExecutionMode.normal) throw const FormatException('Choose each or pair, not both');
      mode = lower == 'each' ? ExecutionMode.each : ExecutionMode.pair;
    } else if (lower.startsWith('eq ')) {
      if (hasEquipment) throw const FormatException('Use one equipment tag; separate items with commas');
      hasEquipment = true;
      final value = tag.substring(3).trim();
      final loads = RegExp(r'(\d+(?:\.\d+)?)\s*(kg|lb)\b', caseSensitive: false).allMatches(value).toList();
      if (loads.length > 1) throw const FormatException('Specify a single planned load');
      if (loads.isNotEmpty) {
        final load = loads.single;
        weight = double.parse(load[1]!) * (load[2]!.toLowerCase() == 'lb' ? 0.45359237 : 1);
        equipment = (value.substring(0, load.start) + value.substring(load.end)).trim();
      } else {
        equipment = value;
      }
      if (equipment!.isEmpty) equipment = null;
    } else {
      throw FormatException('Unknown tag: $tag');
    }
    return '';
  }).trim();
  if (text.contains('<') || text.contains('>') || text.contains('+') || text.contains('(') || text.contains(')')) {
    throw const FormatException('Invalid movement; separate group members with + and use * before reps');
  }
  final timed = RegExp(r'^(.+?)(?:\s*[:*]\s*|\s+)(\d+)\s*(sec(?:onds?)?|min(?:utes?)?)$', caseSensitive: false).firstMatch(text);
  final reps = RegExp(r'^(.+?)\s*\*\s*(\d+)$').firstMatch(text);
  if (timed == null && reps == null) throw const FormatException('Enter * reps or a duration (e.g. 20 sec)');
  final match = timed ?? reps!;
  final title = match[1]!.trim();
  final target = int.parse(match[2]!);
  if (title.isEmpty || title.contains('*') || target <= 0) throw const FormatException('Enter a movement and a positive target');
  if (timed != null && mode != ExecutionMode.normal) {
    throw const FormatException('Each and pair are currently supported for repetition targets only');
  }
  return NotationMove(title, PlannedSet(
    reps: timed == null ? target : null,
    sec: timed == null ? null : target * (timed[3]!.toLowerCase().startsWith('min') ? 60 : 1),
    equipment: equipment,
    weightKg: weight ?? 0,
    executionMode: mode,
  ));
}
