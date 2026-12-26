import 'package:flutter/material.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/input_model.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:uuid/uuid.dart';

class _Peer extends FfiModel {
  _Peer(super.parent);
  @override
  Rect? get rect => const Rect.fromLTWH(0, 0, 4000, 4000);
}

class _Viewer extends Fake implements FFI {
  @override
  final id = 'test-viewer';
  @override
  final sessionId = UuidValue('00000000-0000-4000-8000-000000000001');
  @override
  final closed = false;
  @override
  final connType = ConnType.defaultConn;
  @override
  late final ffiModel = _Peer(WeakReference(this));
  @override
  late final inputModel = InputModel(WeakReference(this));
  @override
  late final canvasModel = CanvasModel(WeakReference(this));
}

void main() {
  testWidgets(
      'the docked toolbar takes its own strip and the mouse still hits the same spot',
      (tester) async {
    final ffi = _Viewer();
    final canvas = ffi.canvasModel;
    final hidden = false.obs;
    canvas.toolbarHidden = hidden;
    addTearDown(() => stateGlobal.fullscreen.value = false);

    // Clicks 100px below the top of the image, wherever the image starts.
    num? remoteY(double strip) => ffi.inputModel
        .handlePointerDevicePos(kPointerEventKindMouse, 50,
            CanvasModel.topToEdge + strip + 100, false, kMouseEventTypeDefault)
        ?.y;

    expect(canvas.toolbarDockHeight, 0, reason: 'not connected yet');
    final full = canvas.getSize().height;

    ffi.ffiModel.pi.isSet.value = true;
    expect(canvas.toolbarDockHeight, kRemoteToolbarDockHeight);
    expect(canvas.getSize().height, full - kRemoteToolbarDockHeight);
    expect(remoteY(kRemoteToolbarDockHeight), 100);

    hidden.value = true;
    expect(canvas.getSize().height, full);
    expect(remoteY(0), 100);

    hidden.value = false;
    stateGlobal.fullscreen.value = true;
    expect(canvas.docksToolbar, isFalse);
    expect(canvas.toolbarDockHeight, 0);
    expect(remoteY(0), 100);
  }, skip: kStartXDevEdition != 'technician');

  test('other editions keep the floating toolbar', () {
    final ffi = _Viewer();
    ffi.ffiModel.pi.isSet.value = true;
    expect(ffi.canvasModel.docksToolbar, isFalse);
    expect(ffi.canvasModel.toolbarDockHeight, 0);
  }, skip: kStartXDevEdition == 'technician');
}
