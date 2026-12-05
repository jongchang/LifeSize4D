"""Create a tiny baked cloth-on-sphere scene for the D-NeRF smoke render."""

import sys
from pathlib import Path

import bpy


def material(obj, name, color):
    surface = bpy.data.materials.new(name)
    surface.use_nodes = True
    surface.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (*color, 1)
    obj.data.materials.append(surface)


def main(output):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    subject = bpy.data.collections.new("Subject")
    scene.collection.children.link(subject)

    bpy.ops.mesh.primitive_uv_sphere_add(segments=24, ring_count=12, radius=0.55)
    sphere = bpy.context.object
    sphere.modifiers.new("Cloth collision", "COLLISION")
    material(sphere, "Sphere", (0.11, 0.31, 0.42))

    bpy.ops.mesh.primitive_grid_add(x_subdivisions=21, y_subdivisions=21, size=1.75, location=(0, 0, 0.79))
    cloth = bpy.context.object
    material(cloth, "Cloth", (0.88, 0.24, 0.08))
    simulation = cloth.modifiers.new("Cloth", "CLOTH")
    thick = cloth.modifiers.new("Fabric thickness", "SOLIDIFY")
    thick.thickness = 0.02

    for obj in (sphere, cloth):
        subject.objects.link(obj)
        for collection in list(obj.users_collection):
            if collection != subject:
                collection.objects.unlink(obj)

    for position, power, size in [((1.6, -1.4, 2.8), 135, 2), ((-1.5, 0.8, 1.6), 75, 1.5)]:
        bpy.ops.object.light_add(type="AREA", location=position)
        light = bpy.context.object
        light.data.energy = power
        light.data.shape = "DISK"
        light.data.size = size
        light.rotation_euler = (-light.location).to_track_quat("-Z", "Y").to_euler()

    scene.frame_end = 10
    simulation.point_cache.frame_end = 10
    scene.frame_set(1)
    output.parent.mkdir(parents=True, exist_ok=True)
    with bpy.context.temp_override(object=cloth, active_object=cloth, point_cache=simulation.point_cache):
        result = bpy.ops.ptcache.bake(bake=True)
    if "FINISHED" not in result or not simulation.point_cache.is_baked:
        raise RuntimeError("cloth cache did not bake")
    bpy.ops.wm.save_as_mainfile(filepath=str(output.resolve()))


if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    if len(args) != 1:
        raise SystemExit("usage: blender -b -P make_smoke_scene.py -- smoke.blend")
    main(Path(args[0]))
