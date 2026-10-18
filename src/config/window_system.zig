//! The window system a program asks for, and its tuning.

pub const WindowSystemApi = enum { glfw };

pub const WindowSystemConfig = union(WindowSystemApi) {
    glfw: GlfwConfig,
};

pub const GlfwConfig = struct {};
