import 'package:dio/dio.dart';

import '../../domain/security/dep_scan.dart';

/// Looks dependencies up in the public OSV database (https://osv.dev).
/// Returns null when the network cannot answer, so the app never blocks.
class OsvService {
  OsvService([Dio? dio])
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 20),
              validateStatus: (s) => s != null && s < 500,
            ),
          );
  final Dio _dio;

  static const endpoint = 'https://api.osv.dev/v1/querybatch';
  static const chunk = 400;

  Future<List<VulnFinding>?> scan(List<Dep> deps) async {
    final out = <VulnFinding>[];
    try {
      for (var i = 0; i < deps.length; i += chunk) {
        final part = deps.sublist(
          i,
          i + chunk > deps.length ? deps.length : i + chunk,
        );
        final r = await _dio.post<dynamic>(
          endpoint,
          data: DepScan.batchBody(part),
        );
        if (r.statusCode != 200) return null;
        out.addAll(DepScan.parseBatch(part, r.data));
      }
      return out;
    } on DioException {
      return null;
    }
  }
}
