import 'package:dio/dio.dart';

import '../domain/tools/edit_guards.dart';

/// Checks that a dependency version really exists in the public registries
/// (Maven Central, Google Maven, Gradle Plugin Portal, pub.dev). Returns
/// null when the network cannot answer, so the app never blocks on a guess.
class VersionChecker {
  VersionChecker([Dio? dio])
    : _dio = dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 8),
              validateStatus: (s) => s != null && s < 500,
            ),
          );
  final Dio _dio;

  Future<bool?> exists(DepRef d) async {
    try {
      switch (d.kind) {
        case 'pub':
          final r = await _dio.get<dynamic>(
            'https://pub.dev/api/packages/${d.name}/versions/${d.version}',
          );
          return r.statusCode == 200;
        case 'plugin':
          final path = '${d.name.replaceAll('.', '/')}/${d.name}.gradle.plugin/${d.version}/'
              '${d.name}.gradle.plugin-${d.version}.pom';
          return await _anyOk([
            'https://plugins.gradle.org/m2/$path',
            'https://repo.maven.apache.org/maven2/$path',
            'https://dl.google.com/android/maven2/$path',
          ]);
        default:
          final parts = d.name.split(':');
          if (parts.length != 2) return null;
          final path =
              '${parts[0].replaceAll('.', '/')}/${parts[1]}/${d.version}/${parts[1]}-${d.version}.pom';
          return await _anyOk([
            'https://repo.maven.apache.org/maven2/$path',
            'https://dl.google.com/android/maven2/$path',
            'https://plugins.gradle.org/m2/$path',
          ]);
      }
    } on DioException {
      return null;
    }
  }

  Future<bool?> _anyOk(List<String> urls) async {
    var reached = false;
    for (final u in urls) {
      try {
        final r = await _dio.head<dynamic>(u);
        reached = true;
        if (r.statusCode == 200) return true;
      } on DioException {
        // try the next registry
      }
    }
    return reached ? false : null;
  }
}
