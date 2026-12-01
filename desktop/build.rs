fn main() {
    println!("cargo:rerun-if-changed=packaging/windows.rc");
    println!("cargo:rerun-if-changed=packaging/icon.ico");
    // Does nothing for macOS and Linux targets
    embed_resource::compile("packaging/windows.rc", embed_resource::NONE).manifest_required().unwrap();
}
