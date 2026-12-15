# Contribuir

Las mejoras son bienvenidas si mantienen el alcance: alternar de forma segura entre `Receive` y `Share` en Windows.

## Reglas técnicas

- El motor canónico vive en `skill/switch-ethernet-mode/scripts/ethernet-mode.ps1`.
- La app debe incrustar ese archivo; no dupliques comandos de red en C#.
- Conserva el guardarraíl `-Apply` y la confirmación previa a cambios.
- No modifiques adaptadores ajenos a source/target.
- No uses ping como única prueba de Internet.
- Mantén la UI con una sola acción principal.

## Antes de enviar un cambio

```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1
powershell -ExecutionPolicy Bypass -File .\skill\switch-ethernet-mode\scripts\ethernet-mode.ps1 -Action Status
```

Las pruebas que ejecutan `Receive` o `Share` cambian la red. Documenta el entorno físico, confirma el modo final y nunca las automatices en una sesión remota dependiente de Ethernet.
