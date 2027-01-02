import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;

import 'api/lanzou_client.dart';
import 'drive_cache.dart';

/// 网盘写入完成后的统一失效入口；MCP 与传输层只需上报语义变更。
abstract interface class DriveMutationSink {
  Future<void> record(DriveMutation mutation);
}

/// 包装网盘写入并在成功后作废受影响的目录缓存。
final class DriveMutationService implements DriveMutationSink {
  DriveMutationService(this._cache);

  final DriveCache _cache;

  @override
  Future<void> record(DriveMutation mutation) async {
    // 内存失效与页面通知在调用瞬间同步完成；根快照清盘在后台排队，
    // 不阻塞界面操作或 MCP 返回结果。
    unawaited(_cache.invalidateForMutation(mutation));
  }

  Future<T> _run<T>(DriveMutation mutation, Future<T> Function() write) async {
    final result = await write();
    await record(mutation);
    return result;
  }

  Future<String> createFolder(
    LanzouClient client,
    String parentId,
    String name, {
    String desc = '',
    CancelToken? cancelToken,
    Object? origin,
  }) => _run(
    DriveMutation(
      accountUid: client.uid,
      kind: DriveMutationKind.createFolder,
      parentId: parentId,
      origin: origin,
    ),
    () => client.mkdir(parentId, name, desc: desc, cancelToken: cancelToken),
  );

  Future<void> deleteFile(
    LanzouClient client, {
    required String parentId,
    required String fileId,
    CancelToken? cancelToken,
    Object? origin,
  }) => _run(
    DriveMutation(
      accountUid: client.uid,
      kind: DriveMutationKind.deleteFile,
      parentId: parentId,
      itemId: fileId,
      origin: origin,
    ),
    () => client.deleteItem(id: fileId, isFile: true, cancelToken: cancelToken),
  );

  Future<void> deleteFolder(
    LanzouClient client, {
    required String parentId,
    required String folderId,
    CancelToken? cancelToken,
    Object? origin,
  }) => _run(
    DriveMutation(
      accountUid: client.uid,
      kind: DriveMutationKind.deleteFolder,
      parentId: parentId,
      itemId: folderId,
      origin: origin,
    ),
    () => client.deleteItem(
      id: folderId,
      isFile: false,
      cancelToken: cancelToken,
    ),
  );

  Future<void> moveFile(
    LanzouClient client, {
    required String sourceFolderId,
    required String targetFolderId,
    required String fileId,
    CancelToken? cancelToken,
    Object? origin,
  }) => _run(
    DriveMutation(
      accountUid: client.uid,
      kind: DriveMutationKind.moveFile,
      parentId: sourceFolderId,
      targetFolderId: targetFolderId,
      itemId: fileId,
      origin: origin,
    ),
    () => client.moveFile(fileId, targetFolderId, cancelToken: cancelToken),
  );

  Future<void> renameFile(
    LanzouClient client, {
    required String parentId,
    required String fileId,
    required String name,
    CancelToken? cancelToken,
    Object? origin,
  }) => _run(
    DriveMutation(
      accountUid: client.uid,
      kind: DriveMutationKind.renameFile,
      parentId: parentId,
      itemId: fileId,
      origin: origin,
    ),
    () => client.setFileName(fileId, name, cancelToken: cancelToken),
  );

  Future<void> renameFolder(
    LanzouClient client, {
    required String parentId,
    required String folderId,
    required String name,
    CancelToken? cancelToken,
    Object? origin,
  }) => _run(
    DriveMutation(
      accountUid: client.uid,
      kind: DriveMutationKind.renameFolder,
      parentId: parentId,
      itemId: folderId,
      origin: origin,
    ),
    () => client.renameFolder(folderId, name, cancelToken: cancelToken),
  );

  Future<void> updateFileDescription(
    LanzouClient client, {
    required String parentId,
    required String fileId,
    required String description,
    CancelToken? cancelToken,
    Object? origin,
  }) => _run(
    DriveMutation(
      accountUid: client.uid,
      kind: DriveMutationKind.updateFileDescription,
      parentId: parentId,
      itemId: fileId,
      origin: origin,
    ),
    () => client.setDesc(fileId, description, cancelToken: cancelToken),
  );

  Future<void> updateFolderDescription(
    LanzouClient client, {
    required String parentId,
    required String folderId,
    required String description,
    CancelToken? cancelToken,
    Object? origin,
  }) => _run(
    DriveMutation(
      accountUid: client.uid,
      kind: DriveMutationKind.updateFolderDescription,
      parentId: parentId,
      itemId: folderId,
      origin: origin,
    ),
    () => client.setFolderDesc(folderId, description, cancelToken: cancelToken),
  );

  Future<void> updateFilePassword(
    LanzouClient client, {
    required String parentId,
    required String fileId,
    required String password,
    CancelToken? cancelToken,
    Object? origin,
  }) => _run(
    DriveMutation(
      accountUid: client.uid,
      kind: DriveMutationKind.updateFilePassword,
      parentId: parentId,
      itemId: fileId,
      origin: origin,
    ),
    () => client.setPasswd(fileId, password, cancelToken: cancelToken),
  );

  Future<void> updateFolderPassword(
    LanzouClient client, {
    required String parentId,
    required String folderId,
    required String password,
    CancelToken? cancelToken,
    Object? origin,
  }) => _run(
    DriveMutation(
      accountUid: client.uid,
      kind: DriveMutationKind.updateFolderPassword,
      parentId: parentId,
      itemId: folderId,
      origin: origin,
    ),
    () => client.setFolderPasswd(folderId, password, cancelToken: cancelToken),
  );
}
