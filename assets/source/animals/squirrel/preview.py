"""Runs ../preview_animal.py unchanged in logic, but with the held prop (prop.cone) hidden in the rest stills and left
out of the framing box; it is shown only in sit clips, where the paws hold it (the engine does the same: it shows a
prop only when the behaviour wants it).
blender -b --factory-startup --python preview.py -- squirrel sit.idle:1 climb:0.3 alarm:0.5
"""
import os
path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "preview_animal.py")
src = open(path).read()
a = "meshes = [o for o in sc.objects if o.type == 'MESH' and o.parent and o.parent.type == 'ARMATURE']\n"
b = a + ("props = [o for o in meshes if o.name.startswith('prop.')]\n"
         "meshes = [o for o in meshes if o not in props]\n"
         "for o in props:\n    o.hide_render = True\n")
c = "    arm.animation_data_create(); arm.animation_data.action = act\n"
d = c + "    for o in props:\n        o.hide_render = not clip.startswith('sit')\n"
assert a in src and c in src, "preview_animal.py changed: update preview.py"
code = compile(src.replace(a, b).replace(c, d), os.path.abspath(path), "exec")
exec(code, {"__name__": "__main__", "__file__": os.path.abspath(path)})
