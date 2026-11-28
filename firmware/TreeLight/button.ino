// ================== КНОПКА ==================
// 1 клик - вкл/выкл, 2 клика - следующий эффект, удержание - яркость (направление меняется)
void button() {
  static bool dir = 1;
  btn.tick();
  if (btn.hasClicks(1)) {
    cfg.power = !cfg.power;
    if (!cfg.power) stripShow(0);
    EEcfg.update();
    notifyState(nullptr);
  }
  if (btn.hasClicks(2)) {
    forceTmr.stop();
    switchEff(true);
  }
  if (btn.step() && cfg.power) {
    int bri = cfg.bright + (dir ? 20 : -20);
    cfg.bright = constrain(bri, 5, 255);
    EEcfg.update();
    notifyState(nullptr);
  }
  if (btn.releaseStep()) dir = !dir;
}
