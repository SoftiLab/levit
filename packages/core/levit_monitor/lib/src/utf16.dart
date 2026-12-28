/// Returns a prefix of at most [maxLength] UTF-16 code units without
/// splitting a surrogate pair. The limit must be within `0..text.length`.
String truncateUtf16(String text, int maxLength) {
  var end = maxLength;
  if (end > 0 && end < text.length) {
    final prev = text.codeUnitAt(end - 1);
    final next = text.codeUnitAt(end);
    if (prev >= 0xD800 && prev <= 0xDBFF && next >= 0xDC00 && next <= 0xDFFF) {
      end--;
    }
  }
  return text.substring(0, end);
}
