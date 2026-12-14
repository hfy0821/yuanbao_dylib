//
//  YBRules.h
//  内置默认规则（可被 Documents 下的规则文件或本地偏好覆盖）
//

#import <Foundation/Foundation.h>

/// 内置默认规则 JSON 文本
NSString *YBDefaultRulesJSON(void);

/// 规则 JSON 结构：
/// {
///   "version": 1,
///   "tasks": [
///     { "id": "daily", "name": "每日提问",
///       "steps": [ { "action": "tap", "text": "去提问", "timeout": 8000, "scroll": 2 },
///                  { "action": "input", "text": "...", "hint": "发消息" },
///                  { "action": "waitGone", "text": "停止生成", "timeout": 90000 } ] }
///   ]
/// }
///
/// 支持的 action：
///   wait      {ms}
///   log       {text}
///   tap       {text, matches:"exact|contains", timeout, scroll}
///   input     {text, hint}
///   waitText  {text, matches, timeout}
///   waitGone  {text, matches, timeout}
///   swipe     {dir:"up|down"}
///   close     {}                     —— 依次尝试 关闭/取消/知道了/完成
///   redeem    {items:[...]}          —— 商城自动兑换
///   assert    {text, matches}        —— 不存在即判定失败
