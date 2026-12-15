// Lists connected gamepads, one per line, named exactly as RPCS3's SDL handler names them
// ("<SDL gamepad name> <n>"), using the same SDL library and hints RPCS3 uses.
#include <SDL3/SDL.h>
#include <stdio.h>
#include <string.h>

int main(void)
{
    SDL_SetHint(SDL_HINT_JOYSTICK_THREAD, "1");
    SDL_SetHint(SDL_HINT_JOYSTICK_HIDAPI_PS3, "1");
    if (!SDL_Init(SDL_INIT_GAMEPAD))
        return 1;

    // Bluetooth and HID pads can take a moment to show up after start.
    for (int i = 0; i < 10; i++) { SDL_PumpEvents(); SDL_Delay(50); }

    int count = 0;
    SDL_JoystickID* ids = SDL_GetGamepads(&count);
    const char* seen[64];
    int seen_n[64];
    int distinct = 0;
    for (int i = 0; ids && i < count; i++)
    {
        SDL_Gamepad* pad = SDL_OpenGamepad(ids[i]);
        if (!pad) continue;
        if (SDL_IsJoystickVirtual(ids[i])) { SDL_CloseGamepad(pad); continue; }
        const char* name = SDL_GetGamepadName(pad);
        if (!name) name = "";
        int n = 1;
        for (int j = 0; j < distinct; j++)
            if (strcmp(seen[j], name) == 0) n = ++seen_n[j];
        if (n == 1 && distinct < 64) { seen[distinct] = SDL_strdup(name); seen_n[distinct++] = 1; }
        printf("%s %d\n", name, n);
        SDL_CloseGamepad(pad);
    }
    SDL_free(ids);
    SDL_Quit();
    return 0;
}
