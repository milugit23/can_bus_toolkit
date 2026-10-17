import 'dart:typed_data';

import 'package:can_bus_toolkit/core.dart';
import 'package:can_bus_toolkit/obd.dart';
import 'package:can_bus_toolkit/src/obd/isotp/isotp_frame.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

Uint8List bytes(int n, [int seed = 0]) =>
    Uint8List.fromList(List.generate(n, (i) => (i + seed) & 0xFF));

void main() {
  group('PCI helpers', () {
    test('STmin encoding', () {
      expect(IsoTpPci.encodeStMin(Duration.zero), 0);
      expect(IsoTpPci.encodeStMin(const Duration(milliseconds: 5)), 5);
      expect(IsoTpPci.encodeStMin(const Duration(milliseconds: 500)), 0x7F);
      expect(IsoTpPci.encodeStMin(const Duration(microseconds: 300)), 0xF3);
      expect(IsoTpPci.encodeStMin(const Duration(microseconds: 50)), 0xF1);
      expect(IsoTpPci.decodeStMin(0x10), const Duration(milliseconds: 16));
      expect(IsoTpPci.decodeStMin(0xF9), const Duration(microseconds: 900));
      expect(IsoTpPci.decodeStMin(0x80), const Duration(milliseconds: 127));
      expect(IsoTpPci.decodeStMin(0xFA), const Duration(milliseconds: 127));
    });

    test('segmentation', () {
      const o = IsoTpOptions();
      expect(IsoTpPci.segment(Uint8List.fromList([1, 2]), o), [
        [2, 1, 2, 0xAA, 0xAA, 0xAA, 0xAA, 0xAA],
      ]);
      const none = IsoTpOptions(padding: IsoTpPadding.none);
      expect(IsoTpPci.segment(Uint8List.fromList([1, 2]), none), [
        [2, 1, 2],
      ]);
      final frames = IsoTpPci.segment(bytes(20), none);
      expect(frames.first, [0x10, 20, 0, 1, 2, 3, 4, 5]);
      expect(frames[1], [0x21, 6, 7, 8, 9, 10, 11, 12]);
      expect(frames[2], [0x22, 13, 14, 15, 16, 17, 18, 19]);
      final long = IsoTpPci.segment(bytes(4095), o);
      expect(long.first.sublist(0, 2), [0x1F, 0xFF]);
      expect(long, hasLength(1 + 585));
      expect(long[16][0], 0x20); // sequence number wraps 15 -> 0
      expect(
        () => IsoTpPci.segment(Uint8List(0), o),
        throwsA(isA<IsoTpException>()),
      );
      expect(
        () => IsoTpPci.segment(Uint8List(4096), o),
        throwsA(isA<IsoTpException>()),
      );
    });

    test('options copyWith', () {
      const o = IsoTpOptions();
      final c = o.copyWith(
        padding: IsoTpPadding.none,
        paddingByte: 0x55,
        blockSize: 2,
        stMin: const Duration(milliseconds: 3),
        nBs: const Duration(milliseconds: 10),
        nCr: const Duration(milliseconds: 20),
        maxWaitFrames: 1,
      );
      expect(
        (c.padding, c.paddingByte, c.blockSize, c.maxWaitFrames),
        (IsoTpPadding.none, 0x55, 2, 1),
      );
      expect(
        (c.stMin, c.nBs, c.nCr),
        (
          const Duration(milliseconds: 3),
          const Duration(milliseconds: 10),
          const Duration(milliseconds: 20),
        ),
      );
      expect(o.copyWith().paddingByte, 0xAA);
    });
  });

  group('channel', () {
    late VirtualCanNetwork network;
    late Monitor monitor;
    late IsoTpChannel a;
    late IsoTpChannel b;

    void setUpChannels({
      IsoTpOptions aOpts = const IsoTpOptions(),
      IsoTpOptions bOpts = const IsoTpOptions(),
      bool ext = false,
    }) {
      network = VirtualCanNetwork();
      monitor = Monitor(network);
      a = IsoTpChannel(
        network.createBus(name: 'a'),
        txId: 0x700,
        rxId: 0x708,
        isExtended: ext,
        options: aOpts,
      );
      b = IsoTpChannel(
        network.createBus(name: 'b'),
        txId: 0x708,
        rxId: 0x700,
        isExtended: ext,
        options: bOpts,
      );
    }

    test(
      'single frame round trip with padding',
      () => fake((_) async {
        setUpChannels();
        final got = b.messages.first;
        await a.send(Uint8List.fromList([0x3E, 0x00]));
        expect(await got, [0x3E, 0x00]);
        expect(monitor.withId(0x700).single.data, [
          2,
          0x3E,
          0,
          0xAA,
          0xAA,
          0xAA,
          0xAA,
          0xAA,
        ]);
      }),
    );

    test(
      'no padding sends short frames',
      () => fake((_) async {
        setUpChannels(aOpts: const IsoTpOptions(padding: IsoTpPadding.none));
        final got = b.messages.first;
        await a.send(Uint8List.fromList([1]));
        await got;
        expect(monitor.withId(0x700).single.dlc, 2);
      }),
    );

    test(
      '4095-byte payload with 29-bit IDs',
      () => fake((_) async {
        setUpChannels(ext: true);
        final payload = bytes(4095, 7);
        final got = b.messages.first;
        await a.send(payload);
        expect(await got, payload);
        expect(monitor.withId(0x700).length, 586);
        expect(
          monitor.withId(0x708).single.data[0],
          0x30,
        ); // one flow control, BS 0
      }),
    );

    test(
      'block size and STmin from the receiver are honoured',
      () => fake((async) async {
        setUpChannels(
          bOpts: const IsoTpOptions(
            blockSize: 3,
            stMin: Duration(milliseconds: 5),
          ),
        );
        final got = b.messages.first;
        await a.send(bytes(50));
        expect(await got, bytes(50));
        final fcs = monitor.withId(0x708);
        expect(fcs, hasLength(3)); // 7 CFs in blocks of 3
        expect(fcs.first.data.sublist(0, 3), [0x30, 3, 5]);
        final cfs = monitor.withId(0x700).skip(1).toList();
        expect(cfs, hasLength(7));
        for (var i = 1; i < 3; i++) {
          expect(
            cfs[i].timestamp - cfs[i - 1].timestamp,
            greaterThanOrEqualTo(const Duration(milliseconds: 5)),
          );
        }
      }),
    );

    test(
      'microsecond STmin is rounded up to 1 ms',
      () => fake((_) async {
        setUpChannels(
          bOpts: const IsoTpOptions(stMin: Duration(microseconds: 300)),
        );
        final got = b.messages.first;
        await a.send(bytes(20));
        await got;
        final cfs = monitor.withId(0x700).skip(1).toList();
        expect(
          cfs[1].timestamp - cfs[0].timestamp,
          greaterThanOrEqualTo(const Duration(milliseconds: 1)),
        );
      }),
    );

    group('flow control from a scripted receiver', () {
      late VirtualCanBus peer;

      void scripted(List<List<int>> fcs) {
        network = VirtualCanNetwork();
        a = IsoTpChannel(
          network.createBus(),
          txId: 0x700,
          rxId: 0x708,
          options: const IsoTpOptions(maxWaitFrames: 2),
        );
        peer = network.createBus(name: 'peer');
        var next = 0;
        peer.frames.listen((f) {
          if (f.id == 0x700 && f.data[0] >> 4 == 1 && next < fcs.length) {
            for (final fc in fcs.skip(next)) {
              peer.send(CanFrame.standard(0x708, fc));
            }
            next = fcs.length;
          }
        });
      }

      test(
        'WAIT then continue',
        () => fake((_) async {
          scripted([
            [0x31, 0, 0],
            [0x31, 0, 0],
            [0x30, 0, 0],
          ]);
          await a.send(bytes(20));
        }),
      );

      test(
        'too many WAIT frames',
        () => fake((_) async {
          scripted([
            [0x31, 0, 0],
            [0x31, 0, 0],
            [0x31, 0, 0],
          ]);
          await expectLater(a.send(bytes(20)), throwsA(isA<IsoTpException>()));
        }),
      );

      test(
        'overflow and invalid status abort',
        () => fake((_) async {
          scripted([
            [0x32, 0, 0],
          ]);
          await expectLater(
            a.send(bytes(20)),
            throwsA(
              isA<IsoTpException>().having(
                (e) => e.message,
                'm',
                contains('overflow'),
              ),
            ),
          );
          scripted([
            [0x35, 0, 0],
          ]);
          await expectLater(
            a.send(bytes(20)),
            throwsA(
              isA<IsoTpException>().having(
                (e) => e.message,
                'm',
                contains('Invalid'),
              ),
            ),
          );
        }),
      );

      test(
        'N_Bs timeout without flow control',
        () => fake((_) async {
          scripted([]);
          await expectLater(
            a.send(bytes(20)),
            throwsA(isA<CanTimeoutException>()),
          );
        }),
      );
    });

    group('receiver robustness', () {
      late VirtualCanBus raw;
      late List<Object> received;

      void setUpRaw({IsoTpOptions opts = const IsoTpOptions()}) {
        network = VirtualCanNetwork();
        monitor = Monitor(network);
        b = IsoTpChannel(
          network.createBus(),
          txId: 0x708,
          rxId: 0x700,
          options: opts,
        );
        raw = network.createBus(name: 'raw');
        received = [];
        b.messages.listen(received.add, onError: received.add);
      }

      Future<void> rawSend(List<int> d, {int id = 0x700}) =>
          raw.send(CanFrame.standard(id, d));

      test(
        'malformed and unexpected frames are ignored',
        () => fake((async) async {
          setUpRaw();
          await rawSend([0x00, 1]); // SF length 0
          await rawSend([0x08, 1, 2, 3, 4, 5, 6, 7]); // SF length 8
          await rawSend([0x05, 1, 2]); // SF longer than frame
          await rawSend([0x10, 0x05, 1, 2, 3, 4, 5, 6]); // FF length < 8
          await rawSend([0x10, 0x10, 1, 2]); // FF shorter than 8 bytes
          await rawSend([0x21, 1, 2, 3, 4, 5, 6, 7]); // CF without FF
          await rawSend([0x30, 0, 0]); // unsolicited FC
          await rawSend([0x40, 0, 0]); // reserved PCI
          await rawSend([0x02, 9, 9], id: 0x701); // other ID
          await raw.send(CanFrame.remote(0x700, dlc: 2));
          async.flushMicrotasks();
          expect(received, isEmpty);
          expect(monitor.withId(0x708), isEmpty);
        }),
      );

      test(
        'sequence error is reported',
        () => fake((async) async {
          setUpRaw();
          await rawSend([0x10, 20, 1, 2, 3, 4, 5, 6]);
          await rawSend([0x22, 1, 2, 3, 4, 5, 6, 7]);
          async.flushMicrotasks();
          expect(received.single, isA<IsoTpException>());
        }),
      );

      test(
        'N_Cr timeout is reported',
        () => fake((async) async {
          setUpRaw(opts: const IsoTpOptions(nCr: Duration(milliseconds: 200)));
          await rawSend([0x10, 20, 1, 2, 3, 4, 5, 6]);
          await Future<void>.delayed(const Duration(milliseconds: 250));
          expect(received.single, isA<CanTimeoutException>());
        }),
      );

      test(
        'a new single frame aborts a reception in progress',
        () => fake((async) async {
          setUpRaw();
          await rawSend([0x10, 20, 1, 2, 3, 4, 5, 6]);
          await rawSend([0x02, 0xAB, 0xCD]);
          await rawSend([0x21, 1, 2, 3, 4, 5, 6, 7]);
          await Future<void>.delayed(const Duration(seconds: 2));
          expect(received.single, [0xAB, 0xCD]);
        }),
      );

      test(
        'block size makes the receiver send flow control per block',
        () => fake((async) async {
          setUpRaw(opts: const IsoTpOptions(blockSize: 2));
          await rawSend([0x10, 27, 0, 1, 2, 3, 4, 5]);
          for (var sn = 1; sn <= 3; sn++) {
            await rawSend([0x20 | sn, ...List.filled(7, sn)]);
          }
          async.flushMicrotasks();
          expect(monitor.withId(0x708), hasLength(2));
          expect(received.single, hasLength(27));
        }),
      );
    });

    test(
      'request, receive and unclaimed messages',
      () => fake((async) async {
        setUpChannels();
        b.messages.listen((m) {
          if (m[0] == 0x22) {
            b.send(Uint8List.fromList([0x7F, 0x22, 0x78]));
            b.send(
              Uint8List.fromList([0x62, 0xF1, 0x90, 1, 2, 3, 4, 5, 6, 7, 8]),
            );
          }
        });
        final first = await a.request(Uint8List.fromList([0x22, 0xF1, 0x90]));
        expect(first, [0x7F, 0x22, 0x78]);
        // The final response arrived before receive() was called; it must not be lost.
        async.flushMicrotasks();
        final second = await a.receive();
        expect(second.sublist(0, 3), [0x62, 0xF1, 0x90]);
        await expectLater(
          a.receive(timeout: const Duration(milliseconds: 100)),
          throwsA(isA<CanTimeoutException>()),
        );
      }),
    );

    test(
      'request timeout and close',
      () => fake((_) async {
        setUpChannels();
        await expectLater(
          a.request(Uint8List.fromList([0x10, 0x01])),
          throwsA(isA<CanTimeoutException>()),
        );
        final pending = a.receive(timeout: const Duration(seconds: 10));
        final check = expectLater(
          pending,
          throwsA(isA<CanBusClosedException>()),
        );
        await a.close();
        await a.close();
        await check;
        expect(
          () => a.send(Uint8List.fromList([1])),
          throwsA(isA<CanBusClosedException>()),
        );
        expect(
          () => a.request(Uint8List.fromList([1])),
          throwsA(isA<CanBusClosedException>()),
        );
        expect(() => a.receive(), throwsA(isA<CanBusClosedException>()));
      }),
    );

    test(
      'close while waiting for flow control',
      () => fake((async) async {
        network = VirtualCanNetwork();
        a = IsoTpChannel(network.createBus(), txId: 0x700, rxId: 0x708);
        final sending = a.send(bytes(20));
        final check = expectLater(
          sending,
          throwsA(isA<CanBusClosedException>()),
        );
        async.flushMicrotasks();
        await a.close();
        await check;
      }),
    );

    test(
      'errors while a request waits complete the request',
      () => fake((async) async {
        network = VirtualCanNetwork();
        a = IsoTpChannel(network.createBus(), txId: 0x700, rxId: 0x708);
        final raw = network.createBus(name: 'raw');
        raw.frames.listen((f) {
          if (f.id == 0x700 && f.data[0] == 0x01) {
            raw.send(CanFrame.standard(0x708, [0x10, 20, 1, 2, 3, 4, 5, 6]));
            raw.send(CanFrame.standard(0x708, [0x23, 1, 2, 3, 4, 5, 6, 7]));
          }
        });
        await expectLater(
          a.request(Uint8List.fromList([1])),
          throwsA(isA<IsoTpException>()),
        );
      }),
    );
  });
}
