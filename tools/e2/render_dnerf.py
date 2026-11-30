"""Render a Blender subject to D-NeRF PNGs and camera manifests."""

import argparse
import json
import math
import sys
from pathlib import Path

import bpy
from mathutils import Vector


def command_line(scene):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--collection", required=True, help="collection containing all subject geometry")
    parser.add_argument("--out", type=Path, required=True, help="new output directory")
    parser.add_argument("--start", type=int, default=scene.frame_start)
    parser.add_argument("--end", type=int, help="inclusive end; defaults to start + 71")
    parser.add_argument("--size", type=int, default=800, help="width and height in pixels")
    parser.add_argument("--engine", choices=("eevee", "cycles"), default="eevee")
    parser.add_argument("--samples", type=int, default=32)
    parser.add_argument("--ring-counts", type=int, nargs="+", default=[13, 13, 13])
    parser.add_argument("--elevations", type=float, nargs="+", default=[-10, 20, 50])
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else [])
    if args.end is None:
        args.end = args.start + 71
    if not scene.frame_start <= args.start < args.end <= scene.frame_end:
        parser.error("choose at least two frames within the scene timeline")
    if args.size < 1 or args.samples < 1:
        parser.error("--size and --samples must be positive")
    if len(args.ring_counts) != len(args.elevations) or len(args.ring_counts) not in (2, 3):
        parser.error("specify two or three paired ring counts and elevations")
    if any(count < 1 for count in args.ring_counts):
        parser.error("ring camera counts must be positive")
    if any(not -90 < angle < 90 for angle in args.elevations):
        parser.error("ring elevations must be between -90 and 90 degrees")
    return args


def subject_bounds(scene, collection, frames):
    subjects = [
        obj for obj in collection.all_objects
        if obj.type in {"MESH", "CURVE", "SURFACE", "FONT", "META"} and not obj.hide_render
    ]
    if not subjects:
        raise ValueError(f"no renderable geometry in {collection.name!r}")
    low = Vector((math.inf,) * 3)
    high = Vector((-math.inf,) * 3)
    for frame in frames:
        scene.frame_set(frame)
        graph = bpy.context.evaluated_depsgraph_get()
        for subject in subjects:
            evaluated = subject.evaluated_get(graph)
            for corner in evaluated.bound_box:
                point = evaluated.matrix_world @ Vector(corner)
                for axis in range(3):
                    low[axis] = min(low[axis], point[axis])
                    high[axis] = max(high[axis], point[axis])
    center = (low + high) / 2
    radius = (high - low).length / 2
    if not math.isfinite(radius) or radius <= 0:
        raise ValueError("subject must have finite, non-zero bounds")
    return center, radius, low, high


def camera_directions(ring_counts, elevations):
    directions = []
    for ring, (count, angle) in enumerate(zip(ring_counts, elevations)):
        elevation = math.radians(angle)
        for index in range(count):
            yaw = math.tau * (index + (ring % 2) * 0.5) / count
            directions.append(Vector((
                math.cos(elevation) * math.cos(yaw),
                math.cos(elevation) * math.sin(yaw),
                math.sin(elevation),
            )))
    directions.append(Vector((0, 0, 1)))
    return directions


def camera_splits(count):
    # Hold out entire viewpoints, keeping the same timeline in every split.
    holdouts_per_split = max(1, count // 10)
    splits = ["train"] * count
    for index in range(2 * holdouts_per_split):
        camera_index = (2 * index + 1) * count // (4 * holdouts_per_split)
        splits[camera_index] = "val" if index % 2 == 0 else "test"
    return splits


def setup_render(scene, args, radius):
    scene.render.engine = "CYCLES" if args.engine == "cycles" else "BLENDER_EEVEE_NEXT"
    if args.engine == "cycles":
        scene.cycles.samples = args.samples
    else:
        scene.eevee.taa_render_samples = args.samples

    render = scene.render
    render.film_transparent = True
    render.use_motion_blur = False
    render.use_border = False
    render.use_compositing = False
    render.use_sequencer = False
    render.use_multiview = False
    render.use_file_extension = True
    render.resolution_x = render.resolution_y = args.size
    render.resolution_percentage = 100
    render.pixel_aspect_x = render.pixel_aspect_y = 1
    render.image_settings.file_format = "PNG"
    render.image_settings.color_mode = "RGBA"
    render.image_settings.color_depth = "8"

    lens = bpy.data.cameras.new("D-NeRF lens")
    lens.lens_unit = "FOV"
    lens.sensor_fit = "HORIZONTAL"
    lens.angle = math.radians(42)
    lens.clip_start = radius * 0.05
    lens.clip_end = radius * 20
    camera = bpy.data.objects.new("D-NeRF camera", lens)
    scene.collection.objects.link(camera)
    scene.camera = camera
    return camera


def write_json(path, contents):
    path.write_text(json.dumps(contents, indent=2, allow_nan=False) + "\n", encoding="utf-8")


def main():
    scene = bpy.context.scene
    args = command_line(scene)
    collection = bpy.data.collections.get(args.collection)
    if collection is None or collection not in scene.collection.children_recursive:
        raise ValueError(f"missing scene collection {args.collection!r}")

    frames = range(args.start, args.end + 1)
    out = args.out.resolve()
    if out.exists():
        raise FileExistsError(out)
    center, radius, low, high = subject_bounds(scene, collection, frames)
    camera = setup_render(scene, args, radius)
    directions = camera_directions(args.ring_counts, args.elevations)
    splits = camera_splits(len(directions))

    camera_poses = []
    for direction in directions:
        camera.location = center + direction * (3.3 * radius)
        camera.rotation_euler = (-direction).to_track_quat("-Z", "Y").to_euler()
        bpy.context.view_layer.update()
        matrix = camera.matrix_world.copy()
        # Normalize only positions. Rotations, pixel projection, and source lighting stay unchanged.
        matrix.translation = (matrix.translation - center) / radius
        camera_poses.append([list(row) for row in matrix])

    out.mkdir(parents=True)
    split_frames = {split: [] for split in ("train", "val", "test")}
    for split in split_frames:
        (out / split).mkdir()

    for frame in frames:
        scene.frame_set(frame)
        # Apply the generated camera after frame_set, which can switch cameras through timeline markers.
        scene.camera = camera
        time = (frame - args.start) / (args.end - args.start)
        for index, (direction, split, pose) in enumerate(zip(directions, splits, camera_poses)):
            camera.location = center + direction * (3.3 * radius)
            camera.rotation_euler = (-direction).to_track_quat("-Z", "Y").to_euler()
            relative_path = f"{split}/cam{index:02d}_f{frame - args.start:04d}"
            png = out / f"{relative_path}.png"
            scene.render.filepath = str(png)
            result = bpy.ops.render.render(write_still=True)
            if "FINISHED" not in result or not png.is_file():
                raise RuntimeError(f"render did not write {png}")
            split_frames[split].append({
                "file_path": relative_path, "time": time, "transform_matrix": pose,
            })

    for split, records in split_frames.items():
        write_json(out / f"transforms_{split}.json", {
            "camera_angle_x": camera.data.angle_x,
            "frames": records,
        })
    fps = scene.render.fps / scene.render.fps_base
    write_json(out / "meta.json", {
        "source_collection": collection.name,
        "coordinate_system": "Blender/OpenGL camera-to-world, +Z up",
        "source_center": list(center),
        "source_bounds_min": list(low),
        "source_bounds_max": list(high),
        "normalized_units_per_source_unit": 1 / radius,
        "source_scene_unit_scale": scene.unit_settings.scale_length,
        "frame_start": args.start,
        "frame_end": args.end,
        "frame_count": len(frames),
        "fps": fps,
        "duration_s": (args.end - args.start) / fps,
        "image_size": args.size,
        "engine": args.engine,
        "samples": args.samples,
        "split_camera_counts": {split: splits.count(split) for split in split_frames},
    })
    print(f"Wrote {len(frames) * len(directions)} PNGs and D-NeRF transforms to {out}")


if __name__ == "__main__":
    main()
