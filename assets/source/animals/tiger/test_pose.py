"""Parts in flat colours, at rest and in a test pose (jaw open, head turned, a fore paw lifted, tail up)."""
import bpy, math, os, sys
from mathutils import Vector, Quaternion
outdir = sys.argv[sys.argv.index("--") + 1]
sc = bpy.context.scene
rig = bpy.data.objects["tiger"]
cols = [(0.8, 0.5, 0.2), (0.9, 0.8, 0.3), (0.9, 0.2, 0.2), (0.3, 0.8, 0.3), (0.3, 0.6, 0.9), (0.6, 0.3, 0.8),
        (0.2, 0.7, 0.7), (0.9, 0.5, 0.7), (0.5, 0.5, 0.2), (0.4, 0.4, 0.9)]
for i, n in enumerate(rig["galley_parts"]):
    bpy.data.objects[n].color = cols[i] + (1,)
sc.render.engine = 'BLENDER_WORKBENCH'
sh = sc.display.shading; sh.light = 'STUDIO'; sh.color_type = 'OBJECT'; sh.show_object_outline = True
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
cam.data.type = 'ORTHO'
def shot(name, loc, w, tgt=(0, 0.1, 0.55), res=(1000, 700)):
    cam.location = loc; cam.rotation_euler = (Vector(tgt) - Vector(loc)).to_track_quat('-Z', 'Y').to_euler()
    cam.data.ortho_scale = w; sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.filepath = os.path.join(outdir, name + ".png"); bpy.ops.render.render(write_still=True)
def rot_world(pb, axis, deg):
    R = pb.bone.matrix_local.to_quaternion()
    q = Quaternion(axis, math.radians(deg))
    pb.rotation_quaternion = R.inverted() @ q @ R @ pb.rotation_quaternion
shot("parts_side", (3, 0.15, 0.6), 2.6)
shot("parts_q3", (-2.2, -2.2, 1.3), 2.6)
P = rig.pose.bones
rot_world(P["jaw"], (1, 0, 0), -28)
rot_world(P["neck"], (0, 0, 1), 20); rot_world(P["head"], (0, 0, 1), 15)
rot_world(P["spine.1"], (0, 0, 1), 6); rot_world(P["spine.2"], (0, 0, 1), 6)
P["ik.FL"].location = (0, 0, 0)
P["ik.FL"].location = P["ik.FL"].bone.matrix_local.to_3x3().inverted() @ Vector((0, -0.12, 0.22))
P["leg.FL.3"].rotation_quaternion = Quaternion((1, 0, 0), math.radians(-50))
for i in range(6):
    rot_world(P[f"tail.{i}"], (1, 0, 0), -12)
rot_world(P["ear.L"], (0, 0, 1), -30)
bpy.context.view_layer.update()
shot("pose_q3", (-2.2, -2.2, 1.3), 2.6)
shot("pose_head", (-1.2, -2.0, 1.2), 0.7, tgt=(0, -0.8, 0.9), res=(800, 800))
