import 'dart:io';

import 'package:dio/dio.dart';

/// Why the provider gave no list, so that an empty screen says what to check.
enum CatalogFailure {
  serverNotFound(
    'Serveur introuvable\n'
    'Vérifiez l\'adresse de la playlist et votre connexion. '
    'Le nom du serveur est peut-être bloqué ou n\'existe plus.',
  ),
  unreachable(
    'Le serveur du fournisseur ne répond pas\n'
    'Vérifiez votre connexion ou réessayez plus tard.',
  ),
  refused(
    'Accès refusé par le fournisseur\n'
    'Vérifiez l\'identifiant, le mot de passe et la date de fin de '
    'l\'abonnement. Le fournisseur peut aussi bloquer l\'appli ou votre '
    'connexion.',
  ),
  rateLimited(
    'Trop de demandes envoyées au fournisseur\n'
    'Attendez quelques minutes avant d\'actualiser.',
  ),
  serverError(
    'Le serveur du fournisseur est en panne\n'
    'Réessayez plus tard.',
  ),
  unexpected(
    'Réponse inattendue du serveur\n'
    'Vérifiez l\'adresse de la playlist : ce n\'est pas une réponse '
    'Xtream Codes.',
  );

  const CatalogFailure(this.message);

  /// First line: what happened; second line: what to check.
  final String message;

  // `{"user_info":{"auth":0}}`, decoded or still a text.
  static final RegExp _authZero = RegExp(r'\bauth"?\s*:\s*"?0\b');

  /// The refusal in the body comes first: some panels send it as a 404.
  static CatalogFailure ofResponse(int? status, Object? body) {
    if (body is Map || body is String) {
      if (_authZero.hasMatch(body.toString())) return refused;
    }
    return switch (status ?? 0) {
      401 || 403 => refused,
      429 => rateLimited,
      >= 500 => serverError,
      _ => unexpected,
    };
  }

  static CatalogFailure ofError(Object error) {
    if (error is! DioException) return unexpected;
    final response = error.response;
    if (response != null) {
      return ofResponse(response.statusCode, response.data);
    }
    final cause = error.error;
    if (cause is SocketException && cause.message.contains('host lookup')) {
      return serverNotFound;
    }
    // The answer arrived but is not the JSON it claims to be.
    return cause is FormatException ? unexpected : unreachable;
  }
}
