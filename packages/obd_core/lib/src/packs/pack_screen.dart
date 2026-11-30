/// Clean-room declarative screen schema for Revline data packs.
///
/// A pack may carry brand-specific *screens* (not just strings): a screen is a
/// grid of cells, each cell one typed block. The idea mirrors how VW-group
/// tools declare diagnostic screens as data, but this schema is Revline's own
/// (see docs/sblk_schema.md in the reference data for the concept).
///
/// Blocks are data only — never code — and are rendered by the app's existing
/// gauge/card widgets.
library;

/// Where a live value comes from.
class PackBinding {
  const PackBinding(this.kind, this.ref);

  /// `pid` | `did` | `dtc` | `vin` | `formula` | ...
  final String kind;

  /// The identifier in that namespace (e.g. `010C` for a PID, `0600` for a DID).
  final String ref;

  factory PackBinding.fromJson(List<dynamic> j) =>
      PackBinding('${j[0]}', '${j[1]}');

  List<String> toJson() => [kind, ref];
}

/// A styled run of text; a run with a [binding] is a live-value slot.
class PackTextRun {
  const PackTextRun({this.text = '', this.color = 0, this.font = 0, this.binding});

  final String text;
  final int color;
  final int font;
  final PackBinding? binding;

  factory PackTextRun.fromJson(Map<String, dynamic> j) => PackTextRun(
        text: '${j['text'] ?? ''}',
        color: (j['color'] as num?)?.toInt() ?? 0,
        font: (j['font'] as num?)?.toInt() ?? 0,
        binding: j['binding'] is List ? PackBinding.fromJson(j['binding'] as List) : null,
      );

  Map<String, dynamic> toJson() => {
        'text': text,
        'color': color,
        'font': font,
        if (binding != null) 'binding': binding!.toJson(),
      };
}

/// The block kinds a screen can contain.
enum PackBlockKind { text, value, bar, button, grid, progress, input }

/// A single typed block.
class PackBlock {
  const PackBlock({
    required this.kind,
    this.runs = const [],
    this.binding,
    this.style,
    this.min,
    this.max,
    this.warnAbove,
    this.redline,
    this.label,
    this.action,
    this.cells,
  });

  final PackBlockKind kind;

  /// Text runs (`text` blocks).
  final List<PackTextRun> runs;

  /// Value source (`value` / `bar` / `progress` blocks).
  final PackBinding? binding;

  /// Value/bar/progress style string (mapped to a gauge style by the app).
  final String? style;

  final double? min, max, warnAbove, redline;
  final String? label; // button label
  final String? action; // button action ref (e.g. an adaptation id)
  final List<PackCell>? cells; // nested cells (`grid` block)

  factory PackBlock.fromJson(Map<String, dynamic> j) {
    final k = j['kind'] as String? ?? 'text';
    return PackBlock(
      kind: PackBlockKind.values.firstWhere((v) => v.name == k,
          orElse: () => PackBlockKind.text),
      runs: [
        for (final r in (j['runs'] as List? ?? const []))
          PackTextRun.fromJson(r as Map<String, dynamic>)
      ],
      binding: j['binding'] is List ? PackBinding.fromJson(j['binding'] as List) : null,
      style: j['style'] as String?,
      min: (j['min'] as num?)?.toDouble(),
      max: (j['max'] as num?)?.toDouble(),
      warnAbove: (j['warnAbove'] as num?)?.toDouble(),
      redline: (j['redline'] as num?)?.toDouble(),
      label: j['label'] as String?,
      action: j['action'] as String?,
      cells: [
        for (final c in (j['cells'] as List? ?? const []))
          PackCell.fromJson(c as Map<String, dynamic>)
      ],
    );
  }

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        if (runs.isNotEmpty) 'runs': [for (final r in runs) r.toJson()],
        if (binding != null) 'binding': binding!.toJson(),
        if (style != null) 'style': style,
        if (min != null) 'min': min,
        if (max != null) 'max': max,
        if (warnAbove != null) 'warnAbove': warnAbove,
        if (redline != null) 'redline': redline,
        if (label != null) 'label': label,
        if (action != null) 'action': action,
        if (cells != null) 'cells': [for (final c in cells!) c.toJson()],
      };
}

/// A cell in a row; a cell is one block spanning one or more columns.
class PackCell {
  const PackCell(this.block, {this.colSpan = 1});

  final PackBlock block;
  final int colSpan;

  factory PackCell.fromJson(Map<String, dynamic> j) => PackCell(
        PackBlock.fromJson(j['block'] as Map<String, dynamic>),
        colSpan: (j['colSpan'] as num?)?.toInt() ?? 1,
      );

  Map<String, dynamic> toJson() => {
        'block': block.toJson(),
        'colSpan': colSpan,
      };
}

/// One row of a screen.
class PackRow {
  const PackRow(this.cells);

  final List<PackCell> cells;

  factory PackRow.fromJson(List<dynamic> j) =>
      PackRow([for (final c in j) PackCell.fromJson(c as Map<String, dynamic>)]);

  List<dynamic> toJson() => [for (final c in cells) c.toJson()];
}

/// A pack-defined screen.
class PackScreen {
  const PackScreen({required this.id, required this.cols, required this.rows});

  final String id;
  final int cols;
  final List<PackRow> rows;

  factory PackScreen.fromJson(Map<String, dynamic> j) => PackScreen(
        id: '${j['id']}',
        cols: (j['cols'] as num?)?.toInt() ?? 1,
        rows: [
          for (final r in (j['rows'] as List? ?? const [])) PackRow.fromJson(r as List)
        ],
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'cols': cols,
        'rows': [for (final r in rows) r.toJson()],
      };
}
