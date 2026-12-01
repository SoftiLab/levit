import 'dart:convert';
import 'dart:typed_data';

typedef Json = Map<String, Object?>;

String _text(Json row, String key, {bool empty = false}) {
  final v = row[key];
  if (v is! String || (!empty && v.trim().isEmpty)) {
    throw FormatException('Invalid $key');
  }
  return v;
}

final class Attachment {
  final String id, name, content;
  const Attachment(this.id, this.name, this.content);
  factory Attachment.fromBytes(String id, String name, Uint8List bytes) =>
      Attachment(id, name, base64Encode(bytes));
  factory Attachment.parse(Json row) {
    final content = _text(row, 'content', empty: true);
    base64Decode(content);
    return Attachment(_text(row, 'id'), _text(row, 'name'), content);
  }
  Json toJson() => {'id': id, 'name': name, 'content': content};
}

final class WorkOrder {
  final String id, title, site, result;
  final bool closed;
  final List<Attachment> attachments;
  const WorkOrder(
    this.id,
    this.title,
    this.site, {
    this.result = '',
    this.closed = false,
    this.attachments = const [],
  });
  WorkOrder edit({
    String? result,
    bool? closed,
    List<Attachment>? attachments,
  }) => WorkOrder(
    id,
    title,
    site,
    result: result ?? this.result,
    closed: closed ?? this.closed,
    attachments: attachments ?? this.attachments,
  );
  Json toJson() => {
    'id': id,
    'title': title,
    'site': site,
    'result': result,
    'closed': closed,
    'attachments': [for (final a in attachments) a.toJson()],
  };
  factory WorkOrder.parse(Json row) {
    final closed = row['closed'], files = row['attachments'];
    if (closed is! bool || files is! List) {
      throw const FormatException('Invalid inspection');
    }
    final attachments = <Attachment>[], ids = <String>{};
    for (final file in files) {
      if (file is! Map<String, Object?>) {
        throw const FormatException('Invalid attachment');
      }
      final a = Attachment.parse(file);
      if (!ids.add(a.id)) {
        throw const FormatException('Duplicate attachment ID');
      }
      attachments.add(a);
    }
    return WorkOrder(
      _text(row, 'id'),
      _text(row, 'title'),
      _text(row, 'site'),
      closed: closed,
      result: _text(row, 'result', empty: true),
      attachments: List.unmodifiable(attachments),
    );
  }
}

const seedOrders = [
  WorkOrder('FD-1042', 'Inspect circulation pumps', 'North Pump House'),
  WorkOrder('FD-1043', 'Check emergency lighting', 'East Transit Hall'),
  WorkOrder('FD-1044', 'Service air handling unit', 'River Annex'),
];
String encodeReport(List<WorkOrder> orders) =>
    const JsonEncoder.withIndent('  ').convert({
      'format': 'field-desk',
      'version': 1,
      'orders': [for (final o in orders) o.toJson()],
    });
List<WorkOrder> decodeReport(String text) {
  final root = jsonDecode(text);
  if (root is! Json ||
      root['format'] != 'field-desk' ||
      root['version'] is! int ||
      root['version'] != 1 ||
      root['orders'] is! List) {
    throw const FormatException('Expected a Field Desk version 1 report');
  }
  final ids = <String>{}, orders = <WorkOrder>[];
  for (final item in root['orders'] as List) {
    if (item is! Json) throw const FormatException('Invalid work order');
    final order = WorkOrder.parse(item);
    if (!ids.add(order.id)) {
      throw const FormatException('Duplicate work order ID');
    }
    orders.add(order);
  }
  return orders;
}
