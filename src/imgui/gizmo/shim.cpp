// ImGuizmo's API as C, for `gizmo.zig` beside it, which declares these by hand.
//
// ImGuizmo is C++ in a namespace, with default arguments and enum parameters, which the bindings
// generator that covers Dear ImGui does not reach. This file is the whole surface used, one function
// per call, and the operation constants exported so a Zig test can check its own copy of them.

#include "imgui.h"
#include "ImGuizmo.h"

extern "C" {

void egg9_gizmo_begin_frame(void) { ImGuizmo::BeginFrame(); }
void egg9_gizmo_set_orthographic(bool orthographic) { ImGuizmo::SetOrthographic(orthographic); }
void egg9_gizmo_set_drawlist(ImDrawList* draw_list) { ImGuizmo::SetDrawlist(draw_list); }
void egg9_gizmo_set_rect(float x, float y, float width, float height) { ImGuizmo::SetRect(x, y, width, height); }
void egg9_gizmo_set_id(int id) { ImGuizmo::SetID(id); }
bool egg9_gizmo_is_using(void) { return ImGuizmo::IsUsing(); }
bool egg9_gizmo_is_over(void) { return ImGuizmo::IsOver(); }

bool egg9_gizmo_manipulate(const float* view, const float* projection, unsigned int operation, int mode, float* matrix, float* delta, const float* snap) {
    return ImGuizmo::Manipulate(view, projection, static_cast<ImGuizmo::OPERATION>(operation), static_cast<ImGuizmo::MODE>(mode), matrix, delta, snap);
}

extern const unsigned int egg9_gizmo_translate_x = ImGuizmo::TRANSLATE_X;
extern const unsigned int egg9_gizmo_translate_y = ImGuizmo::TRANSLATE_Y;
extern const unsigned int egg9_gizmo_translate_z = ImGuizmo::TRANSLATE_Z;
extern const unsigned int egg9_gizmo_rotate_x = ImGuizmo::ROTATE_X;
extern const unsigned int egg9_gizmo_rotate_y = ImGuizmo::ROTATE_Y;
extern const unsigned int egg9_gizmo_rotate_z = ImGuizmo::ROTATE_Z;
extern const unsigned int egg9_gizmo_rotate_screen = ImGuizmo::ROTATE_SCREEN;
extern const unsigned int egg9_gizmo_scale_x = ImGuizmo::SCALE_X;
extern const unsigned int egg9_gizmo_scale_y = ImGuizmo::SCALE_Y;
extern const unsigned int egg9_gizmo_scale_z = ImGuizmo::SCALE_Z;
extern const int egg9_gizmo_mode_local = ImGuizmo::LOCAL;
extern const int egg9_gizmo_mode_world = ImGuizmo::WORLD;

}
