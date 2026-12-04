import '../../shared/api_exception.dart';

Set<String> deferredNodes(Map<String, dynamic> value) {
  final nodes = value['deferNodes'] ?? const [];
  if (nodes is! List || nodes.any((node) => node is! String)) {
    throw const ApiException('request_invalid', status: 400);
  }
  return nodes.cast<String>().toSet();
}
