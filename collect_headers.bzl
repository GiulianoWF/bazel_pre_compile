
load("@rules_pkg//pkg:mappings.bzl", "pkg_files", "strip_prefix")
load("@rules_pkg//pkg:providers.bzl", "PackageFilesInfo")

def _collect_cc_headers_impl(target, ctx):
    """Aspect that collects headers from CcInfo."""
    if CcInfo not in target:
        return []
    
    cc_info = target[CcInfo]
    headers = cc_info.compilation_context.headers
    
    return [OutputGroupInfo(
        headers = headers,
    )]

collect_cc_headers = aspect(
    implementation = _collect_cc_headers_impl,
    # No need for attr_aspects - CcInfo.headers is already transitive
)

def _package_headers_impl(ctx):
    """Rule that collects headers from deps and prepares them for packaging."""
    
    all_headers = []
    for dep in ctx.attr.deps:
        if OutputGroupInfo in dep:
            hdrs = getattr(dep[OutputGroupInfo], "headers", None)
            if hdrs:
                all_headers.extend(hdrs.to_list())
    
    # Now we need to remap paths and copy files
    # External deps have paths like: external/grpc~1.60.0/include/grpc/grpc.h
    # We want: include/grpc/grpc.h
    
    outputs = []
    mappings = []  # List of (output_file, desired_archive_path)
    
    for hdr in all_headers:
        # Compute the destination path
        original_path = hdr.path
        
        # Handle external repository paths
        if original_path.startswith("external/"):
            # external/repo~version/some/path/file.h -> some/path/file.h
            parts = original_path.split("/", 2)  # ["external", "repo~version", "rest"]
            if len(parts) >= 3:
                repo_and_rest = parts[2]
                # Try to find common include patterns
                dest_path = _compute_include_path(parts[1], repo_and_rest)
            else:
                dest_path = original_path
        else:
            dest_path = original_path
        
        # Create a symlink or copy in the output tree
        out_file = ctx.actions.declare_file("collected_headers/" + dest_path)
        ctx.actions.symlink(
            output = out_file,
            target_file = hdr,
        )
        outputs.append(out_file)
    
    return [DefaultInfo(files = depset(outputs))]

def _compute_include_path(repo_name, path):
    """
    Heuristic to strip repository-specific prefixes and get a clean include path.
    
    Different repos have different structures:
    - grpc: include/grpc/grpc.h -> grpc/grpc.h
    - abseil: absl/base/base.h -> absl/base/base.h  
    - protobuf: src/google/protobuf/message.h -> google/protobuf/message.h
    """
    
    # Common patterns to strip
    prefixes_to_strip = [
        "include/",
        "src/",
    ]
    
    for prefix in prefixes_to_strip:
        if path.startswith(prefix):
            return path[len(prefix):]
    
    return path

package_headers = rule(
    implementation = _package_headers_impl,
    attrs = {
        "deps": attr.label_list(
            aspects = [collect_cc_headers],
            providers = [CcInfo],
        ),
        "strip_prefixes": attr.string_list(
            default = ["include/", "src/"],
            doc = "Prefixes to strip from header paths",
        ),
    },
)
