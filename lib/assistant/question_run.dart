import 'package:dio/dio.dart';

/// One live recognition request per presentation page. Replayed unlock events
/// must not restart work after an edit, a cancellation, or a submission.
class QuestionRun {
  final _handled = <String>{};
  final _submitted = <String>{};
  CancelToken? _token;
  String? _id;
  String? get id => _id;
  bool handled(String id) => _handled.contains(id);
  bool submitted(String? id) => _submitted.contains(id);
  bool claimSubmission(String id) => _submitted.add(id);
  void allowManualRetry(String id) => _submitted.remove(id);

  CancelToken? start(String id, {required bool manual}) {
    if (_token != null || id.isEmpty || submitted(id)) return null;
    if (!manual && handled(id)) return null;
    _handled.add(id);
    _id = id;
    return _token = CancelToken();
  }

  bool current(CancelToken token, String? displayedId) =>
      !token.isCancelled && identical(_token, token) && displayedId == _id;

  void cancel({String? edited}) {
    if (edited != null) _handled.add(edited);
    _token?.cancel();
    _token = null;
    _id = null;
  }

  bool finish(CancelToken token) {
    if (!identical(token, _token)) return false;
    _token = null;
    _id = null;
    return true;
  }
}
