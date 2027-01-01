///解析JS代码, 返回定义的变量, Js代码必须合法
Map<String, String> getVariablesFromJsCode(String html){
  Map<String, String> variables = {};

  RegExp variableRegex = RegExp(r"var\s+(\w+)\s*=\s*(.*?);");
  var matches = variableRegex.allMatches(html);

  for (Match match in matches) {
    final name = match.group(1);
    final rawValue = match.group(2);
    if (name == null || rawValue == null) continue;
    final value = rawValue.trim();
    if (value.isEmpty) {
      variables[name] = value;
      continue;
    }
    if (value.length >= 2 &&
        ((value[0] == '"' && value[value.length - 1] == '"') ||
            (value[0] == "'" && value[value.length - 1] == "'"))) {
      variables[name] = value.substring(1, value.length - 1);
    } else {
      variables[name] = value;
    }
  }
  return variables;
}