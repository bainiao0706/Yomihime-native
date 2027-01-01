import 'package:flutter/services.dart';
import '../foundation/app.dart';
import '../suwayomi/suwayomi_service.dart';

void mouseSideButtonCallback(){
  final prefs = SuwayomiService.instance;
  if (prefs.appLockEnabled && !prefs.appUnlocked) return;
  if(App.canPop){
    App.globalBack();
  } else {
    final navState = App.mainNavigatorKey?.currentState;
    if (navState?.canPop() ?? false) {
      navState?.pop();
    }
  }
}

///监听鼠标侧键, 若为下键, 则调用返回
void listenMouseSideButtonToBack() async{
  if(!App.isWindows){
    return;
  }
  const channel = EventChannel("com.github.pacalini.pica_comic/mouse");
  await for(var res in channel.receiveBroadcastStream()){
    if(res == 0){
      mouseSideButtonCallback();
    }
  }
}