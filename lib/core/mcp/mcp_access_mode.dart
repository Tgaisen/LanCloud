/// MCP 敏感能力的访问策略。
///
/// [forbidden] 不注册对应工具；[askEveryTime] 每次使用都需用户在蓝云确认；
/// [allowed] 允许 MCP 客户端直接使用，不再逐次询问。
enum McpAccessMode { forbidden, askEveryTime, allowed }
