///从画廊链接中获取画廊id
String getGalleryId(String url){
  var i = url.indexOf("/g/");
  if (i == -1) return "";
  i += 3;
  final end = url.indexOf('/', i);
  if (end == -1) {
    return url.substring(i);
  }
  return url.substring(i, end);
}