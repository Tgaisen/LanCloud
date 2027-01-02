import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/api/models.dart';
import 'package:lancloud/core/drive_cache.dart';
import 'package:lancloud/core/drive_mutation_service.dart';
import 'package:lancloud/core/mcp/mcp_drive_service.dart';
import 'package:lancloud/core/mcp/mcp_drive_write_service.dart';

import 'support/mcp_test_support.dart';

final class _RecordingMutationSink implements DriveMutationSink {
  final List<DriveMutation> mutations = [];

  @override
  Future<void> record(DriveMutation mutation) async {
    mutations.add(mutation);
  }
}

void main() {
  late FakeMcpDriveGateway gateway;
  late McpDriveService reads;
  late McpDriveWriteService writes;
  late DateTime now;

  setUp(() {
    now = DateTime.utc(2026, 12, 20, 12);
    gateway = FakeMcpDriveGateway(
      accounts: const [
        McpGatewayAccount(uid: 'uid-1', nickname: '测试账号', username: ''),
      ],
      activeUid: 'uid-1',
    );
    gateway.foldersByFolder = {
      McpDriveService.defaultFolderId: (
        folders: [
          LzFolder(id: 'folder-a', name: '原文件夹', desc: '原简介'),
          LzFolder(id: 'folder-b', name: '目标文件夹', desc: ''),
        ],
        path: const [],
      ),
      'folder-b': (
        folders: const [],
        path: [PathNode(id: 'folder-b', name: '目标文件夹')],
      ),
    };
    gateway.filesByFolder = {
      McpDriveService.defaultFolderId: [
        LzFile(id: 'file-1', name: '原文件.txt', time: '', size: ''),
        LzFile(id: 'file-2', name: '待移动.txt', time: '', size: ''),
      ],
      'folder-b': const [],
    };
    reads = McpDriveService(gateway);
    writes = McpDriveWriteService(
      gateway: gateway,
      reads: reads,
      now: () => now,
      planIdGenerator: () => 'plan_test_1',
      pendingTtl: const Duration(minutes: 10),
      approvedTtl: const Duration(minutes: 5),
    );
    addTearDown(writes.dispose);
  });

  test('准备阶段不修改网盘，未确认不能执行，确认后逐项完成', () async {
    final plan = await writes.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.createFolder,
          parentId: '-1',
          newName: '新文件夹',
          description: '新简介',
        ),
        McpDriveActionRequest(
          kind: McpDriveChangeKind.renameFolder,
          parentId: '-1',
          itemId: 'folder-a',
          newName: '相册',
        ),
        McpDriveActionRequest(
          kind: McpDriveChangeKind.renameFile,
          parentId: '-1',
          itemId: 'file-1',
          newName: '新名字.txt',
        ),
        McpDriveActionRequest(
          kind: McpDriveChangeKind.moveFile,
          parentId: '-1',
          itemId: 'file-2',
          targetFolderId: 'folder-b',
        ),
      ],
    );

    expect(plan.status, McpDrivePlanStatus.pendingConfirmation);
    expect(plan.actions, hasLength(4));
    expect(plan.actions[2].requiresMembership, isTrue);
    expect(plan.actions[3].parentPath, isEmpty);
    expect(plan.actions[3].targetFolderPath.single.id, 'folder-b');
    expect(plan.actions[3].targetFolderPath.single.name, '目标文件夹');
    expect(writes.pendingConfirmation?.plan.id, plan.id);
    expect(gateway.mutations, isEmpty);
    await expectLater(
      writes.apply(plan.id),
      throwsA(
        isA<McpDriveException>().having(
          (error) => error.code,
          'code',
          'confirmation_required',
        ),
      ),
    );
    expect(gateway.mutations, isEmpty);

    expect(writes.approve(plan.id), isTrue);
    final result = await writes.apply(plan.id);

    expect(result.plan.status, McpDrivePlanStatus.completed);
    expect(result.plan.results.every((item) => item.succeeded), isTrue);
    expect(result.plan.results.first.resultId, 'created-folder');
    expect(gateway.mutations, [
      'createFolder',
      '-1:新文件夹:新简介',
      'renameFolder',
      'folder-a:相册',
      'renameFile',
      'file-1:新名字.txt',
      'moveFile',
      'file-2:folder-b',
    ]);
    await expectLater(
      writes.apply(plan.id),
      throwsA(
        isA<McpDriveException>().having(
          (error) => error.code,
          'code',
          'request_finished',
        ),
      ),
    );
  });

  test('MCP 写入成功后按操作上报受影响目录，失败项不上报', () async {
    final sink = _RecordingMutationSink();
    final localWrites = McpDriveWriteService(
      gateway: gateway,
      reads: reads,
      mutations: sink,
      now: () => now,
      planIdGenerator: () => 'plan_mutation_1',
      pendingTtl: const Duration(minutes: 10),
      approvedTtl: const Duration(minutes: 5),
    );
    addTearDown(localWrites.dispose);
    final plan = await localWrites.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.createFolder,
          parentId: '-1',
          newName: '新文件夹',
        ),
        McpDriveActionRequest(
          kind: McpDriveChangeKind.renameFolder,
          parentId: '-1',
          itemId: 'folder-a',
          newName: '相册',
        ),
        McpDriveActionRequest(
          kind: McpDriveChangeKind.renameFile,
          parentId: '-1',
          itemId: 'file-1',
          newName: '新名字.txt',
        ),
        McpDriveActionRequest(
          kind: McpDriveChangeKind.moveFile,
          parentId: '-1',
          itemId: 'file-2',
          targetFolderId: 'folder-b',
        ),
      ],
    );
    localWrites.approve(plan.id);

    final result = await localWrites.apply(plan.id);

    expect(result.plan.status, McpDrivePlanStatus.completed);
    expect(sink.mutations.map((item) => item.kind), [
      DriveMutationKind.createFolder,
      DriveMutationKind.renameFolder,
      DriveMutationKind.renameFile,
      DriveMutationKind.moveFile,
    ]);
    expect(sink.mutations[0].accountUid, 'uid-1');
    expect(sink.mutations[0].parentId, '-1');
    expect(sink.mutations[1].itemId, 'folder-a');
    expect(sink.mutations[3].parentId, '-1');
    expect(sink.mutations[3].targetFolderId, 'folder-b');
    expect(sink.mutations[3].itemId, 'file-2');

    gateway.failMutation = 'renameFile';
    final failedPlan = await localWrites.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.renameFile,
          parentId: '-1',
          itemId: 'file-1',
          newName: '不会成功.txt',
        ),
      ],
    );
    localWrites.approve(failedPlan.id);
    final recordedBeforeFailure = sink.mutations.length;
    final failedResult = await localWrites.apply(failedPlan.id);

    expect(failedResult.plan.status, McpDrivePlanStatus.completedWithErrors);
    expect(sink.mutations, hasLength(recordedBeforeFailure));
  });

  test('用户拒绝后写入请求结束且不会调用任何写接口', () async {
    final plan = await writes.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.createFolder,
          parentId: '-1',
          newName: '新文件夹',
        ),
      ],
    );

    expect(writes.reject(plan.id), isTrue);
    expect(writes.getPlan(plan.id).status, McpDrivePlanStatus.rejected);
    expect(writes.pendingConfirmation, isNull);
    await expectLater(
      writes.apply(plan.id),
      throwsA(
        isA<McpDriveException>().having(
          (error) => error.code,
          'code',
          'approval_rejected',
        ),
      ),
    );
    expect(gateway.mutations, isEmpty);
  });

  test('关闭二次确认时写入请求直接批准但仍须单独执行并遵守有效期', () async {
    final plan = await writes.prepare(
      requireConfirmation: false,
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.createFolder,
          parentId: '-1',
          newName: '免确认文件夹',
        ),
      ],
    );

    expect(plan.status, McpDrivePlanStatus.approved);
    expect(plan.executionExpiresAt, now.add(const Duration(minutes: 5)));
    expect(writes.pendingConfirmation, isNull);
    expect(writes.reject(plan.id), isFalse);
    expect(gateway.mutations, isEmpty);

    final result = await writes.apply(plan.id);

    expect(result.plan.status, McpDrivePlanStatus.completed);
    expect(gateway.mutations, ['createFolder', '-1:免确认文件夹:']);
  });

  test('确认后项目被外部修改时在执行前终止写入请求', () async {
    final plan = await writes.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.renameFile,
          parentId: '-1',
          itemId: 'file-1',
          newName: '新名字.txt',
        ),
      ],
    );
    gateway.filesByFolder['-1'] = [
      LzFile(id: 'file-1', name: '外部已改名.txt', time: '', size: ''),
      LzFile(id: 'file-2', name: '待移动.txt', time: '', size: ''),
    ];
    writes.approve(plan.id);

    await expectLater(
      writes.apply(plan.id),
      throwsA(
        isA<McpDriveException>().having(
          (error) => error.code,
          'code',
          'request_stale',
        ),
      ),
    );
    expect(writes.getPlan(plan.id).status, McpDrivePlanStatus.failed);
    expect(gateway.mutations, isEmpty);
  });

  test('进行中写入请求和过期写入请求会被拒绝', () async {
    final first = await writes.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.createFolder,
          parentId: '-1',
          newName: '合法名称',
        ),
      ],
    );
    await expectLater(
      writes.prepare(
        actions: const [
          McpDriveActionRequest(
            kind: McpDriveChangeKind.createFolder,
            parentId: '-1',
            newName: '另一个名称',
          ),
        ],
      ),
      throwsA(
        isA<McpDriveException>().having(
          (error) => error.code,
          'code',
          'request_in_progress',
        ),
      ),
    );
    now = now.add(const Duration(minutes: 11));
    expect(writes.getPlan(first.id).status, McpDrivePlanStatus.expired);
    expect(writes.pendingConfirmation, isNull);
  });

  test('单个上游失败记录为部分完成且不重复执行', () async {
    final plan = await writes.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.createFolder,
          parentId: '-1',
          newName: '新文件夹',
        ),
        McpDriveActionRequest(
          kind: McpDriveChangeKind.renameFile,
          parentId: '-1',
          itemId: 'file-1',
          newName: '新名字.txt',
        ),
      ],
    );
    writes.approve(plan.id);
    gateway.failMutation = 'renameFile';

    final result = await writes.apply(plan.id);

    expect(result.plan.status, McpDrivePlanStatus.completedWithErrors);
    expect(result.plan.results.map((item) => item.succeeded), [true, false]);
    expect(result.plan.results.last.errorCode, 'upstream_failed');
    expect(
      gateway.mutations.where((item) => item == 'createFolder'),
      hasLength(1),
    );
  });

  test('允许同目录文件和文件夹重名，以及文件与文件夹使用相同名称', () async {
    gateway.filesByFolder['-1'] = [
      LzFile(id: 'file-1', name: '旧名称.txt', time: '', size: ''),
      LzFile(id: 'file-2', name: '待移动.txt', time: '', size: ''),
      LzFile(id: 'file-3', name: '目标名称.txt', time: '', size: ''),
    ];
    gateway.filesByFolder['folder-b'] = [
      LzFile(id: 'existing-file', name: '待移动.txt', time: '', size: ''),
    ];

    final plan = await writes.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.createFolder,
          parentId: '-1',
          newName: '目标文件夹',
        ),
        McpDriveActionRequest(
          kind: McpDriveChangeKind.createFolder,
          parentId: '-1',
          newName: '待移动.txt',
        ),
        McpDriveActionRequest(
          kind: McpDriveChangeKind.renameFolder,
          parentId: '-1',
          itemId: 'folder-a',
          newName: '目标文件夹',
        ),
        McpDriveActionRequest(
          kind: McpDriveChangeKind.renameFile,
          parentId: '-1',
          itemId: 'file-1',
          newName: '目标名称.txt',
        ),
        McpDriveActionRequest(
          kind: McpDriveChangeKind.moveFile,
          parentId: '-1',
          itemId: 'file-2',
          targetFolderId: 'folder-b',
        ),
      ],
    );
    writes.approve(plan.id);

    final result = await writes.apply(plan.id);

    expect(result.plan.status, McpDrivePlanStatus.completed);
    expect(result.plan.results.every((item) => item.succeeded), isTrue);
    expect(gateway.mutations, contains('createFolder'));
    expect(gateway.mutations, contains('renameFolder'));
    expect(gateway.mutations, contains('renameFile'));
    expect(gateway.mutations, contains('moveFile'));
  });

  test('更新文件和文件夹简介会保存旧值并在确认后执行', () async {
    gateway.filesByFolder['-1'] = [
      LzFile(id: 'file-1', name: '原文件.txt', time: '', size: '', hasDes: true),
      LzFile(id: 'file-2', name: '待移动.txt', time: '', size: ''),
    ];
    gateway.descriptions['file-1'] = '旧文件简介';

    final plan = await writes.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.updateFileDescription,
          parentId: '-1',
          itemId: 'file-1',
          description: '新文件简介',
        ),
        McpDriveActionRequest(
          kind: McpDriveChangeKind.updateFolderDescription,
          parentId: '-1',
          itemId: 'folder-a',
          description: '新文件夹简介',
        ),
      ],
    );

    expect(plan.actions.first.currentDescription, '旧文件简介');
    expect(plan.actions.first.description, '新文件简介');
    expect(plan.actions.last.currentDescription, '原简介');
    expect(plan.actions.last.description, '新文件夹简介');
    expect(gateway.mutations, isEmpty);

    writes.approve(plan.id);
    final result = await writes.apply(plan.id);

    expect(result.plan.status, McpDrivePlanStatus.completed);
    expect(gateway.descriptions['file-1'], '新文件简介');
    expect(gateway.foldersByFolder['-1']?.folders.first.desc, '新文件夹简介');
    expect(gateway.mutations, [
      'setFileDescription',
      'file-1:新文件简介',
      'setFolderDescription',
      'folder-a:新文件夹简介',
    ]);
  });

  test('简介更新部分失败时回滚已经成功的简介变更', () async {
    gateway.filesByFolder['-1'] = [
      LzFile(id: 'file-1', name: '原文件.txt', time: '', size: '', hasDes: true),
      LzFile(id: 'file-2', name: '待移动.txt', time: '', size: ''),
    ];
    gateway.descriptions['file-1'] = '旧文件简介';
    final plan = await writes.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.updateFileDescription,
          parentId: '-1',
          itemId: 'file-1',
          description: '新文件简介',
        ),
        McpDriveActionRequest(
          kind: McpDriveChangeKind.updateFolderDescription,
          parentId: '-1',
          itemId: 'folder-a',
          description: '新文件夹简介',
        ),
      ],
    );
    writes.approve(plan.id);
    gateway.failMutation = 'setFolderDescription';

    final result = await writes.apply(plan.id);

    expect(result.plan.status, McpDrivePlanStatus.completedWithErrors);
    expect(result.plan.results.first.succeeded, isTrue);
    expect(result.plan.results.first.rolledBack, isTrue);
    expect(result.plan.results.last.succeeded, isFalse);
    expect(result.plan.results.last.errorCode, 'upstream_failed');
    expect(gateway.descriptions['file-1'], '旧文件简介');
    expect(gateway.foldersByFolder['-1']?.folders.first.desc, '原简介');
  });

  test('执行前发现简介被外部修改会终止写入请求', () async {
    gateway.filesByFolder['-1'] = [
      LzFile(id: 'file-1', name: '原文件.txt', time: '', size: '', hasDes: true),
    ];
    gateway.descriptions['file-1'] = '旧文件简介';
    final plan = await writes.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.updateFileDescription,
          parentId: '-1',
          itemId: 'file-1',
          description: '新文件简介',
        ),
      ],
    );
    writes.approve(plan.id);
    gateway.descriptions['file-1'] = '外部修改后的简介';

    await expectLater(
      writes.apply(plan.id),
      throwsA(
        isA<McpDriveException>().having(
          (error) => error.code,
          'code',
          'request_stale',
        ),
      ),
    );
    expect(writes.getPlan(plan.id).status, McpDrivePlanStatus.failed);
    expect(gateway.mutations, isEmpty);
  });

  test('文件简介不允许通过 MCP 清空，但文件夹简介可以置空', () async {
    gateway.filesByFolder['-1'] = [
      LzFile(id: 'file-1', name: '原文件.txt', time: '', size: '', hasDes: true),
    ];
    gateway.descriptions['file-1'] = '已有简介';

    await expectLater(
      writes.prepare(
        actions: const [
          McpDriveActionRequest(
            kind: McpDriveChangeKind.updateFileDescription,
            parentId: '-1',
            itemId: 'file-1',
            description: '',
          ),
        ],
      ),
      throwsA(
        isA<McpDriveException>().having(
          (error) => error.code,
          'code',
          'file_description_cannot_be_empty',
        ),
      ),
    );
    expect(gateway.mutations, isEmpty);

    final folderPlan = await writes.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.updateFolderDescription,
          parentId: '-1',
          itemId: 'folder-a',
          description: '',
        ),
      ],
    );
    writes.approve(folderPlan.id);
    final result = await writes.apply(folderPlan.id);
    expect(result.plan.status, McpDrivePlanStatus.completed);
    expect(gateway.foldersByFolder['-1']?.folders.first.desc, '');
  });

  test('原文件简介为空时后续失败无法自动清空回滚值', () async {
    gateway.filesByFolder['-1'] = [
      LzFile(id: 'file-1', name: '原文件.txt', time: '', size: ''),
      LzFile(id: 'file-2', name: '待移动.txt', time: '', size: ''),
    ];
    final plan = await writes.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.updateFileDescription,
          parentId: '-1',
          itemId: 'file-1',
          description: '新建简介',
        ),
        McpDriveActionRequest(
          kind: McpDriveChangeKind.updateFolderDescription,
          parentId: '-1',
          itemId: 'folder-a',
          description: '会失败',
        ),
      ],
    );
    writes.approve(plan.id);
    gateway.failMutation = 'setFolderDescription';

    final result = await writes.apply(plan.id);

    expect(result.plan.status, McpDrivePlanStatus.completedWithErrors);
    expect(result.plan.results.first.succeeded, isTrue);
    expect(result.plan.results.first.rolledBack, isFalse);
    expect(result.plan.results.first.rollbackFailed, isTrue);
  });

  test('修改文件和文件夹提取码需确认并按类型执行', () async {
    gateway.filesByFolder['-1'] = [
      LzFile(id: 'file-1', name: '原文件.txt', time: '', size: '', hasPwd: true),
      LzFile(id: 'file-2', name: '待移动.txt', time: '', size: ''),
    ];

    final plan = await writes.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.updateFilePassword,
          parentId: '-1',
          itemId: 'file-1',
          password: 'new123',
        ),
        McpDriveActionRequest(
          kind: McpDriveChangeKind.updateFolderPassword,
          parentId: '-1',
          itemId: 'folder-a',
          password: 'folder-code',
        ),
      ],
    );

    expect(plan.actions.first.kind, McpDriveChangeKind.updateFilePassword);
    expect(plan.actions.first.currentHasPassword, isTrue);
    expect(plan.actions.first.password, 'new123');
    expect(plan.actions.last.kind, McpDriveChangeKind.updateFolderPassword);
    expect(plan.actions.last.currentHasPassword, isFalse);
    expect(plan.actions.last.password, 'folder-code');
    expect(plan.actions.every((action) => !action.requiresMembership), isTrue);
    expect(gateway.mutations, isEmpty);

    writes.approve(plan.id);
    final result = await writes.apply(plan.id);

    expect(result.plan.status, McpDrivePlanStatus.completed);
    expect(gateway.mutations, [
      'setFilePassword',
      'file-1:new123',
      'setFolderPassword',
      'folder-a:folder-code',
    ]);
    expect(gateway.filesByFolder['-1']?.first.hasPwd, isTrue);
    expect(gateway.foldersByFolder['-1']?.folders.first.hasPwd, isTrue);

    final clear = await writes.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.updateFilePassword,
          parentId: '-1',
          itemId: 'file-1',
          password: '',
        ),
      ],
    );
    expect(clear.actions.single.currentHasPassword, isTrue);
    expect(clear.actions.single.password, isEmpty);
    expect(clear.actions.single.requiresMembership, isTrue);
    writes.approve(clear.id);
    final cleared = await writes.apply(clear.id);

    expect(cleared.plan.status, McpDrivePlanStatus.completed);
    expect(gateway.filesByFolder['-1']?.first.hasPwd, isFalse);
    expect(gateway.mutations.sublist(gateway.mutations.length - 2), [
      'setFilePassword',
      'file-1:',
    ]);
  });

  test('提取码操作校验长度、空值、字段和分类型权限', () async {
    Future<void> expectError(
      List<McpDriveActionRequest> actions,
      String code, {
      Set<McpDriveChangeKind> allowedOperations = allMcpDriveChangeKinds,
    }) async {
      await expectLater(
        writes.prepare(actions: actions, allowedOperations: allowedOperations),
        throwsA(
          isA<McpDriveException>().having((error) => error.code, 'code', code),
        ),
      );
    }

    await expectError(const [
      McpDriveActionRequest(
        kind: McpDriveChangeKind.renameFile,
        parentId: '-1',
        itemId: 'file-1',
        newName: '新名称.txt',
        password: 'a1b2',
      ),
    ], 'invalid_arguments');
    await expectError(const [
      McpDriveActionRequest(
        kind: McpDriveChangeKind.updateFilePassword,
        parentId: '-1',
        itemId: 'file-1',
        password: 'a',
      ),
    ], 'invalid_arguments');
    await expectError(const [
      McpDriveActionRequest(
        kind: McpDriveChangeKind.updateFilePassword,
        parentId: '-1',
        itemId: 'file-1',
        password: '1234567',
      ),
    ], 'invalid_arguments');
    await expectError(const [
      McpDriveActionRequest(
        kind: McpDriveChangeKind.updateFolderPassword,
        parentId: '-1',
        itemId: 'folder-a',
        password: '1234567890123',
      ),
    ], 'invalid_arguments');
    await expectError(const [
      McpDriveActionRequest(
        kind: McpDriveChangeKind.updateFolderPassword,
        parentId: '-1',
        itemId: 'folder-a',
        password: '',
      ),
    ], 'no_change');
    await expectError(
      const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.updateFilePassword,
          parentId: '-1',
          itemId: 'file-1',
          password: 'a1b2',
        ),
      ],
      'operation_not_allowed',
      allowedOperations: const {McpDriveChangeKind.updateFolderPassword},
    );
    await expectError(const [
      McpDriveActionRequest(
        kind: McpDriveChangeKind.updateFolderPassword,
        parentId: '-1',
        itemId: 'folder-a',
        password: 'a1b2',
        newName: '不应接受',
      ),
    ], 'invalid_arguments');
    expect(gateway.mutations, isEmpty);
  });

  test('执行前发现提取码状态被外部修改会终止请求', () async {
    final plan = await writes.prepare(
      actions: const [
        McpDriveActionRequest(
          kind: McpDriveChangeKind.updateFilePassword,
          parentId: '-1',
          itemId: 'file-1',
          password: 'a1b2',
        ),
      ],
    );
    gateway.filesByFolder['-1'] = [
      LzFile(id: 'file-1', name: '原文件.txt', time: '', size: '', hasPwd: true),
      LzFile(id: 'file-2', name: '待移动.txt', time: '', size: ''),
    ];
    writes.approve(plan.id);

    await expectLater(
      writes.apply(plan.id),
      throwsA(
        isA<McpDriveException>().having(
          (error) => error.code,
          'code',
          'request_stale',
        ),
      ),
    );
    expect(writes.getPlan(plan.id).status, McpDrivePlanStatus.failed);
    expect(gateway.mutations, isEmpty);
  });
}
