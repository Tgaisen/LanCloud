# 蓝奏云非官方接口笔记（自用客户端参考）

来源（MIT/Apache 开源实现，仅作协议参考）：
- https://github.com/zaxtyson/LanZouCloud-API （Python, MIT）
- https://github.com/chenhb23/lanzouyun-disk （TypeScript, MIT）
- https://github.com/nekobyran/lanzouplus （Java, MIT）

## 基础地址
- 网盘 API：https://pc.woozooo.com/doupload.php
- 上传：https://pc.woozooo.com/fileup.php
- 面板：https://pc.woozooo.com/account.php / mydisk.php
- 分享页主机：https://pan.lanzouo.com （备用 lanzouw.com / lanzoui.com / lanzoux.com）

## 登录
- Cookie 登录：设置 `ylogin`（uid）+ `phpdisk_info`，GET account.php 验证（页面含"网盘用户登录"即失败）。
- 账号密码登录已弃用，容易触发滑块验证，不建议在 App 内做。

## 账号资料与上传限制
- 新版个人中心：GET `mydisk.php?item=profile&action=mypower`。
- 账号名：`function utcn()` 内 URL 的 `/u/<用户名>` 段（蓝奏登录账号名，不是昵称）。
- 昵称：旧版文件页 GET `myfile.php?item=1&v2`，读取 `input#shownames` 的
  `value`（用户自定义昵称）。
- 每次刷新都独立请求新版个人中心与旧版文件页；任一页失败不阻止另一页结果。
  取不到的身份字段保持空值，由界面按“用户 UID”回退。
- 单文件上限：`单个文件大小<span>100M</span>`；支持 K / M / G / T 单位。
- 允许上传类型：`允许上传类型` 后、`class="mf2"` 区块内的逗号列表（可能含 `<br>`）。
- 单文件上限与允许上传类型只从新版个人中心读取，旧版页失败不影响上传规则；
  解析失败时分别使用 100 MB 与客户端内置完整列表。

## 列表
- 文件列表：POST doupload.php `{task:5, folder_id:<id|-1>, pg:<页码>}` → JSON
  `{info, text:[{id,name_all,time,size,downs,onof,is_des}]}`；`info==0` 表示没有更多页。
- 文件夹列表：POST `doupload.php?uid=<ylogin>` `{task:47, folder_id:<id>}` → `{text:[{fol_id,name,onof,folder_des}], info:[{folderid,name}]}`（info 为路径）。

## 分享文件夹分页
- 分享页解析出 `fid / t / k / lx / uid / puid` 后，POST
  `filemoreajax.php?file=<fid>`；第一页 `pg=1`，每页 50 条。
- 新版密码目录页改用跨站绝对地址 `https://apifile2.woozooo.com/ajaxfolder.php?file=<fid>`，
  `data` 块还会携带 `ls`、`webfoldersign` 等静态字段。客户端完整保留页面表单字段，再按当前
  页请求覆盖 `pg / rep / t / k / pwd`；提取码优先使用调用方传入值，未传入时读取分享链接查询
  串里的 `pwd`。目录请求统一使用移动 UA，并携带 `Referer`、页面 `Origin`、按目标主机计算的
  `Sec-Fetch-Site`（同源 `same-origin`、跨站 `cross-site`）与 `X-Requested-With`，避免严格
  校验的密码目录把已提交提取码的请求仍判为受保护。`ajaxfolder.php` 不可用时再回退同表单的
  旧 `filemoreajax.php` 与官方目录主机。
- 当前蓝奏云把新文件排在前面。收藏更新检测只保存第一页首个文件的
  `id/name_all/time/size` 指纹；`id` 是原始分享条目 id，收藏快照保存它而不是
  随域名变化的完整 URL。
- `zt=1` 返回 `text`；`zt=2` 表示已到末页；`zt=3` 表示提取码错误；
  目录缺少提取码，或服务端仍返回“文件受密码保护…”时，文件夹流程显示“文件夹受密码保护，
  请输入密码继续查看”，MCP 对应 `share_password_required`；其它带 `info` 的响应按服务端原文处理。
  文件夹是否取消分享、需要提取码，
  仍要先重新请求分享页，不能复用旧的 `t/k/fid`。

## 文件详情（doupload.php）
- 读取详情/简介：POST doupload.php `{task:12, file_id:<id>}`。
  本客户端按 `{text:<展示名称>, info:<文件简介>}` 读取；`text` 可覆盖列表接口里的名称，
  `info` 为空表示没有简介。
- task 12 属于补充信息，失败不应阻断分享 URL 获取或下载直链解析。
  `shareInfoOfFile()` 默认用 task 12 补充名称和简介；批量下载只需要基础分享信息，
  会跳过该请求以减少每个文件的网络往返。
- 写入简介使用 task 11，见下方“管理操作”。

## 上传
- POST https://pc.woozooo.com/fileup.php，multipart：
  `task=1, vie=2, ve=2, id=WU_FILE_0, folder_id_bb_n=<folder_id>, name=<文件名>` + 文件字段。
- 响应 `{zt:1, text:[{id,...}]}`；`zt==1` 成功。
- 单文件 ≤100MB 是免费账号常见值；实际上限以账号资料页解析结果为准。
- 文件名有后缀白名单限制；免费账号重命名文件（task 46）需要会员。

## 下载直链（登录态，按文件 id）
1. 取分享信息：POST doupload.php `{task:22, file_id:<id>}` → `{info:{is_newd, f_id, pwd, onof, name}}`。
2. 分享 URL = `is_newd + '/' + f_id`（有提取码时用 `pwd`）。
3. GET 分享页；若响应是 JS 挑战页，用 `acw_sc__v2` 算法（unsbox + hex_xor，见 LanZouCloud-API utils.py）算出 cookie 后重试。
4. 无密码：提取 iframe 的 `src`，GET 之，取 `'sign':...`（可能藏在变量里）。
   有密码：首屏直接有 `sign=xxx&`，另带 `p=<提取码>`。
5. POST `{host}/ajaxm.php` `{action:'downprocess', sign, ves:1}`（有密码时 `{action:'downprocess', sign, p}`）→ `{zt:1, dom, url}`。
6. GET `dom + '/file/' + url`（不跟随重定向），`Location` 即真实直链；若页面提示"网络异常"，走验证流程。

## 管理操作（doupload.php）
- 新建文件夹：task 2 `{parent_id, folder_name, folder_description}`
- 重命名文件夹：task 4 `{folder_id, folder_name, folder_description}`
- 重命名文件：task 46 `{file_id, file_name, type:2}`（会员）
- 删除文件：task 6 `{file_id}`；删除文件夹：task 3 `{folder_id}`
- 移动文件：task 20 `{file_id, folder_id}`；全部文件夹树：task 19 `{file_id:-1}`
- 设置描述：task 11 `{file_id, desc}`；提取码：文件 task 23 / 文件夹 task 16
- 蓝奏云文件简介一旦设置后不允许通过 task 11 置空；MCP 会拒绝空字符串的文件简介
  更新，避免生成必然失败的写入请求。文件夹简介置空会关闭描述显示。
- 通用成功标志：响应 `zt == 1`

## 注意
- 建议设置 Referer 与浏览器 UA；Accept-Language: zh-CN,zh;q=0.9 对直链解析必要。
- 客户端只维护桌面与移动两种 User-Agent：账号接口、初始/PC 分享页、移动验证页及最终下载
  优先使用桌面 UA；移动页回退、目录列表和 `/tp/` 下载页使用移动 UA。两项均可在高级设置中
  分别覆盖，旧版单个 `user_agent` 设置与备份迁移到桌面项；保存后重启应用才应用新值，内嵌
  网页不受这项设置影响。
- 高频访问可能触发滑块/风控；自用小规模使用风险低。

## 本地 MCP 服务

- 只在 Windows、Linux 提供进程内监听器，MCP 终点为 `/mcp`；默认关闭且默认只绑定
  `127.0.0.1`，应用退出后监听随进程结束。
- 传输与 JSON-RPC 生命周期由 `mcp_dart` 管理，使用稳定协议配置并兼容初始化式旧版
  客户端。业务层不直接拼 JSON-RPC，而是调用 `McpDriveService`。
- MCP 对外文案跟随蓝云界面语言：`zh` / `en` 直接使用对应语言，`system` 按当前
  平台语言解析。工具名称、说明、`instructions` 与参数描述在建立会话时生成；工具
  错误、写入请求失败与逐项结果消息按每次响应时的当前语言生成。错误码保持稳定
  英文，核心层不保存最终对外文案。
- 每个 HTTP 请求都要求独立的 `Authorization: Bearer <访问令牌>`。令牌由系统安全
  随机源生成并存入系统加密存储；界面可以复制或轮换，轮换后立即重启监听器。
- 访问权限（允许局域网访问、网盘写入操作及其允许的写入操作、获取网盘分享链接、
  获取网盘文件直链）与启用开关、端口一样是本地运行偏好，不随设置备份恢复；只能在
  MCP 关闭时修改，下次启用生效。
  后三项均为三态：`forbidden`（禁止，默认）、`askEveryTime`（每次使用询问）、
  `allowed`（允许）。禁止时不注册对应工具；每次使用询问时走应用内确认；允许时可直接使用。
  “允许的写入操作”默认包含全部受支持动作，只能在网盘写入非禁止时修改且必须至少保留
  一项；写入工具 schema 与核心执行层都会过滤未勾选的动作，收窄范围会使包含被禁用
  动作的待确认写入请求失效。旧版合并的 `updateItemPassword` 偏好会迁移为同时启用
  `update_file_password` 与 `update_folder_password`，保持原权限范围。
- 默认拒绝所有带 `Origin` 的浏览器请求，并校验 Host 以防 DNS 重绑定。开启“允许局域网
  访问”后绑定 `0.0.0.0`，但认证入口仍只接受回环地址、RFC 1918 私有网段与
  `169.254.0.0/16` 链路本地地址，且继续要求 Bearer 令牌；连接地址会列出可用的局域网
  IPv4 地址。
- 只读工具为 `list_accounts`、`get_account_info`、`list_drive_items`、`get_item`、
  `resolve_share_link`。账号只暴露本地别名和截断哈希标识；
  `get_account_info` 额外返回会员等级、单文件上传上限和允许扩展名，不返回 Cookie、
  原始 uid、登录账号名或下载直链。
- `get_item` 命中非根文件夹时，额外读取网页版目录信息页并以可选字段返回 `size` 与
  `file_count`；根目录不查询统计，统计失败或字段为空时仍返回基础文件夹详情。
  `list_drive_items` 不为每个文件夹批量触发额外统计请求；MCP 不注册 `search_items`，
  也不在服务端执行跨目录遍历搜索，外部客户端可按需逐层调用 `list_drive_items`。
- `resolve_share_link` 接受蓝奏官方及轮换域名（含 `lanzn.com`），以及可公开访问的自定义
  域名、短链接的 http/https 地址，规范化后使用不携带账号 Cookie 的公开客户端解析，并与
  界面的“打开链接”共用 `resolveLanzouShareLink`。URL 含账号信息、非默认端口，或主机/
  解析地址属于本机、私网、链路本地及其它非公网网段时拒绝请求；每次跳转及页面给出的
  iframe、文件 AJAX、目录接口和下载跳转目标都重新校验，最多跟随 8 次重定向。第三方页面
  最终必须呈现蓝奏分享页特征（含明确的失效提示页），普通公网网页不能进入解析器。
- 共用解析器不再按域名或 `/(s/)?b...` 路径猜类型，而是先读取分享页：页面含
  `filemoreajax`、`ajaxfolder.php`、`mbxfolder`、`id="infos"` 等目录特征时按文件夹解析；
  含下载 iframe、文件 AJAX、文件模板或密码入口时按文件解析。桌面 UA 只得到风控空页或
  无法确认类型时，再用移动 UA 读取一次。类型确认后才检查提取码，因此带密码的自定义域名
  或短链文件夹仍返回对应的密码错误，不会被文件流程截断。文件夹使用跳转后的最终页面主机、
  脚本给出的 `filemoreajax.php` / `ajaxfolder.php` 地址及官方目录接口回退；文件分享只返回
  页面元信息并丢弃 `resolveFileShare` 生成的临时直链；文件夹分享只返回第一页文件与
  子文件夹名称，不返回文件、子文件夹链接或提取码。密码缺失、错误、分享失效和页面解析
  失败分别返回稳定错误码。
- 文件页的 `off1` 内容限制提示（如“含有翻墙工具，无法查看文件”）按服务端原文提取，
  不继续误报“下载参数解析失败”。桌面 UA 命中这类提示时自动改用移动 UA：打开链接、MCP
  和文件属性只从移动分享页及 `/tp/` 下载页读取真实名称、大小、时间、分享者和说明；真正下载时
  再从 `vkjxld + hyggid + lanosso` 拼出中转地址，读取“验证并下载”页的 `file` / `sign`，
  等待约 2 秒后 POST `{origin}/file/ajax.php` 换取 CDN 直链并预热下载 Cookie。`sign` 过期、
  请求过早或验证失败时重新获取验证页重试一次。移动页面仍被限制或移动流程失败时，优先把
  服务端原文交给界面显示，避免用通用的页面或下载参数解析错误覆盖真实原因。
- “获取网盘分享链接”和“获取网盘文件直链”分别控制 `get_share_link` 与 `resolve_download_link`。
  设为 `askEveryTime` 时，首次调用只校验目标并创建一次性内存请求，弹出与网盘写入
  请求同一套应用内确认、系统通知和 Windows 任务栏闪烁；用户在蓝云确认后携带
  `request_id` 再次调用，才会读取结果并立即消费请求。待确认 10 分钟、批准后 5 分钟内
  有效，一次只能有一个活动敏感请求。设为 `allowed` 时不创建确认请求，携带目标参数
  调用即可直接返回结果。分享链接结果包含 URL 与提取码；临时直链带有
  `ephemeral=true`。结果只存在于当次响应，不写入请求状态、审计记录或磁盘。
- “网盘写入操作”非 `forbidden` 且“允许的写入操作”非空时开放网盘写入工具
  `prepare_drive_request`、`get_drive_request`、`apply_drive_request`。可提交 `create_folder`、
  `rename_folder`、`rename_file`、`move_file`、
  `update_file_description`、`update_folder_description`、`update_file_password`、
  `update_folder_password`，不开放删除、覆盖、移动文件夹、分享或传输。文件与文件夹
  提取码使用独立动作，输入不再需要 `kind`；文件提取码为 2–6 位，文件夹为 2–12 位，
  空字符串表示关闭提取码。
  生成计划与执行前会核对项目位置、名称及是否已设置提取码，工具结果只返回 `set`/`clear`
  而不回显新提取码，确认弹窗会展示新提取码或关闭操作，并对需要会员的操作显示提示。
  文件重命名和关闭提取码均受蓝奏云会员限制。
  设为 `forbidden` 时不向 `tools/list` 暴露写入工具。
- 蓝奏云允许同目录存在同名文件或同名文件夹，文件和文件夹都按各自 ID 区分。
  因此写入请求中的操作不把名称当作唯一标识，也不再检查项目间同名冲突。界面手动
  新建文件夹仍沿用“同名目录直接复用”的行为；MCP 的 `create_folder` 调用 `mkdir`
  时显式关闭复用，保证每次都创建一个新 ID。
- 生成写入请求时只读取当前目录并校验上述约束，不调用写接口。写入权限为
  `askEveryTime` 时立即在蓝云界面弹出确认，同时发送系统通知并在 Windows 闪烁任务栏；
  待确认写入请求 10 分钟内有效，确认、拒绝或过期后收回提醒。写入权限为 `allowed`
  时，生成阶段直接得到 `approved` 状态，不再弹出应用内确认，但仍须另行调用
  `apply_drive_request`，批准后 5 分钟内有效。写入请求仅保存在内存中，一次只能有一个
  尚未结束的写入请求，且只能执行一次；MCP 工具本身没有批准入口。
- 写入请求的动作保存从顶层文件夹到父目录/目标目录的完整 `{id, name}` 路径链，工具结果
  同时返回 `parent_path`、`target_folder_path`。确认弹窗把它显示成
  `根目录/…/目录`，并在第二行完整显示相关文件夹或文件的 ID，不截断；执行和预检
  仍比较完整 ID 与名称链。
- 写入请求中的简介更新保存旧简介并把新旧文本展示在确认弹窗中；执行前重新读取当前
  简介，若已被外部修改则整个写入请求终止。通过预检后逐项执行并分别返回结果；若任一
  项失败，会对本写入请求中已经成功的简介更新尽力回滚，并在结果中标记 `rolled_back`
  或 `rollback_failed`。
  由于上游不允许清空已设置的文件简介，`update_file_description` 的新简介必须非空；
  原简介为空时若后续动作失败，回滚会标记 `rollback_failed`。
  提取码修改不保存旧值，因此不会自动回滚；其它动作上游接口也没有跨项目事务，仍可能
  出现部分成功，不能盲目重试旧写入请求。
- 读写共享同一个串行执行器，最多允许 8 个排队或在途调用。文件夹分页在能力层
  完成，文件分页沿用蓝奏云页码；超过上限或并发过多时返回工具错误，不继续请求上游。
- 文件名、文件夹名和简介属于外部不可信数据，只能作为结构化结果返回，不能成为
  应用或模型指令。审计记录仅保存在内存中，只记录工具名、时间和成败。
