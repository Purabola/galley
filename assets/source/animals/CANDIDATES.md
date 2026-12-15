# Free model candidates: bear, langur, flycatcher, squirrel, jay

Research done on 2026-12-15. No model files were downloaded; only thumbnails. Thumbnails of every ranked candidate are in
`candidate_thumbs/`, named `<animal>_<rank>_<author>.jpg`.

How each candidate was checked:

- The license, triangle count (Sketchfab `faceCount`, which is triangles), animation count and downloadable flag were
  read from `https://api.sketchfab.com/v3/models/<uid>`. Poly Pizza values were read from the model page data.
- The texture file names were read from `https://sketchfab.com/i/models/<uid>/textures`. These names show where a
  model came from. Game rips keep the game's own names (`a_c_bear_01_..._ab` is Red Dead Redemption 2). AI generators
  leave names such as `<Prompt>_<timestamp>_texture.png` (Meshy), `texture_diffuse/pbr/shaded.png` (Rodin) or
  `<uuid>.glb_basecolor` (Tripo and similar).
- I looked at every thumbnail for anatomy, pose, and how the head and the silhouette read.

On Sketchfab, "CC Attribution" means CC BY 4.0. Poly Pizza models by "Poly by Google" and "jeremy" are CC BY 3.0.
Credit lines follow the pattern in `assets/LICENSES.md`.

Sources searched: the Sketchfab API (licenses `by` and `cc0`, many queries per animal, including Latin and other
language names), Poly Pizza, OpenGameArt (3D art), Quaternius and Smithsonian 3D. Quaternius CC0 animal packs have no
bear, primate, squirrel or songbird. The Smithsonian 3D site returned "temporarily unavailable" (HTTP 403), and the
Smithsonian CC0 models on Sketchfab have no matching animals. OpenGameArt had nothing usable: a cartoon lemur, and
small birds in flight poses only. Poly Haven's 522 models (checked through its API) include no live animals of these
kinds, only statues, toys and a rat.

## Summary

| Animal | Recommended | License | Tris | Rig | Confidence |
| --- | --- | --- | --- | --- | --- |
| Black bear | "American Black Bear" by ucdavisterc | CC BY 4.0 | 3,028 | yes, 1 clip | good |
| Langur | "Shaped Tail Monkey 3D Model Free" by rt699448 | CC BY 4.0 | 482,205 | no | fair; very likely AI-generated |
| Paradise flycatcher | "Titmouse - Animals" by simonustal | CC BY 4.0 | 15,776 | no | good as a body base |
| Abert's squirrel | none good enough; best base is "Squirrel" by Poly by Google | CC BY 3.0 | 844 | no | weak, see fallback |
| Steller's jay | "Blue- Jay" by hendrikReyneke | CC BY 4.0 | 4,444 | no | fair |

## 1. American black bear (`bear`)

| # | Title | Author | License | Tris | Rig / clips | Pose | Thumbnail |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | [American Black Bear](https://sketchfab.com/3d-models/american-black-bear-7c304db470dc4b9f801acf587962f1e5) | ucdavisterc (UC Davis Tahoe Environmental Research Center) | CC BY 4.0 | 3,028 | rigged, 1 clip | standing, neutral | `candidate_thumbs/bear_1_ucdavisterc.jpg` |
| 2 | [Brown Bear (animated)](https://sketchfab.com/3d-models/brown-bear-animated-2f59c850fa4e46c08c3c72dd99a63c4b) | andrey. (Andrey) | CC BY 4.0 | 147,637 | rigged, 1 clip | standing, mouth open | `candidate_thumbs/bear_2_andrey.jpg` |
| 3 | [Bear](https://sketchfab.com/3d-models/bear-ce0d5eb86cf5459bb6bd20244cb44b27) | Nyilonelycompany | CC BY 4.0 | 12,126 | rigged, 1 clip | walking | `candidate_thumbs/bear_3_Nyilonelycompany.jpg` |
| 4 | [Black bear](https://poly.pizza/m/56ym_pyVnel) | Poly by Google (Poly Pizza) | CC BY 3.0 | 666 | no | standing, neutral | `candidate_thumbs/bear_4_PolyByGoogle.jpg` |

1. **Recommended.** This is the correct species. It has no shoulder hump, a straight face profile, upright ears and
   the tan muzzle. The textures are hand-made (`Black_bear_mat_BaseColor.png`, 2048 px, from Substance). The coat is
   black, so the cinnamon default needs a colour ramp on the base colour. The muzzle is already separate and tan. The
   body is a little slim and long-legged, like a young bear; scale it to a 1.5 m body and fill out the belly. The
   triangle count is already inside the budget.
2. The artist states that the model and textures are hand-made. The colour is dark brown, which is close to cinnamon.
   It has no grizzly hump. It needs heavy decimation (147k to 8k). It has one clip only.
3. This is a brown bear (dished face, grizzly look), not a black bear. Two other users (sdpm, kylekip) uploaded the
   same mesh later. The Nyilonelycompany upload is the earliest (2021-05). Use it only if 1 and 2 fail.
4. A faceted low-poly model with a very clear silhouette and a tan muzzle. It has flat colours and no texture detail.
   Use it as a blockout only.

Excluded:

- "Realistic Animated Bear 3D Model" by WildMesh_3D: 7,508 tris and 81 clips, but the textures are named
  `a_c_bear_01_head_000_c0_000_ab_upscayl_...`. That is Red Dead Redemption 2 naming. It is a game rip, and it is
  also a grizzly.
- "Bear Walk" by LostModels2025: no provenance, and it has a grizzly hump.
- "Black Bear from COTW game" by game-ripper: from a game, and CC BY-NC.
- "BEAR ROOOAAAR" by Lahcen.el: stylised, with a grizzly hump.

Paid options, if the owner agrees (Sketchfab Store, standard license, not CC):
["Louisiana Black Bear"](https://sketchfab.com/3d-models/louisiana-black-bear-endangered-50aa4be8e3ec4c2ea69a3fba81497890)
by Nyilonelycompany, US$35, 40k tris, 15 clips.
["Black Bear"](https://sketchfab.com/3d-models/black-bear-004ef54c7cf348f4a4dfea2573864588) by hongnguyen044,
US$49.99, 125k tris, no rig.

## 2. Hanuman (grey) langur (`langur`)

| # | Title | Author | License | Tris | Rig / clips | Pose | Thumbnail |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | [Shaped Tail Monkey 3D Model Free](https://sketchfab.com/3d-models/shaped-tail-monkey-3d-model-free-6de359b350fb450abd9af8be4ec7b4cf) | rt699448 (iRahulRajput) | CC BY 4.0 | 482,205 | no | walking on all fours, tail raised in an S-curve | `candidate_thumbs/langur_1_rt699448.jpg` |
| 2 | [Langoor langur 3d model free](https://sketchfab.com/3d-models/langoor-langur-3d-model-free-e0fb2181f5664d938754992efbcb0a40) | rt699448 (iRahulRajput) | CC BY 4.0 | 669,516 | no | standing upright on two legs | `candidate_thumbs/langur_2_rt699448.jpg` |
| 3 | [monkey](https://poly.pizza/m/0yRz2AkLuuo) | Poly by Google (Poly Pizza) | CC BY 3.0 | 1,368 | no | sitting, tail out behind | `candidate_thumbs/langur_3_PolyByGoogle.jpg` |

1. **Recommended, with a caveat.** It reads clearly as a langur: black face, pale face ruff, crown tuft, long limbs
   and a very long tail. The four-legged walk is close to the engine's ground pose. The coat is tan; recolour it to
   grey. The tail must be straightened and re-rigged so it can hang from a branch. The caveat: it is **very likely
   AI-generated**. The textures are `gltf_embedded_*`. The same uploader posts dozens of "3D Model Free" animals in
   the same lighting and A-pose, and several of them have `<uuid>.glb_basecolor` textures, which AI generators
   produce. No hand-made langur exists on any source I searched, so this is the best free langur.
2. The same uploader, and also very likely AI. Grey-white coat with a dark face, which is the right colours. But the
   pose is human-like upright, with juvenile proportions and a short-looking body. It is worse than 1.
3. A hand-made low-poly monkey with a black face and a long tail. It has flat colours and is not a langur in detail,
   but its silhouette is close. Use it as a blockout or fallback.

Excluded:

- "Langur" by butchnpasta: made with Meshy (stated in its description), 1.3M tris.
- "Spider_Monkey_v1_L2" by Minambiente_Col: its texture is `12958_Spider_Monkey_diff.jpg`. That is the naming of the
  Free3D "printable_models" set, which has a personal-use licence, so the CC BY upload is doubtful.
- "macaque" by toro_ardido_modelos_3d: ripped from Far Cry 3.
- Grey langur scans by Univ. Pisa and Cal Academy: skeletons only, and not downloadable.
- "Monkey" by tomkranis: a cartoon.

Fallback if the AI-generated langur is not acceptable: build it procedurally in Blender from reference photos. Use the
existing tiger pipeline (`spec.py` points, armature, clips). The Poly by Google monkey can serve as the proportion
blockout. No paid langur was found on the Sketchfab Store or Fab. A commissioned, rigged, realistic langur would cost
roughly US$300 to 800 from a freelance creature artist (estimate, not a quote).

## 3. Indian paradise flycatcher (`flycatcher`)

The ribbon tail will be lines. So the need is a small, slim songbird body with a dark head.

| # | Title | Author | License | Tris | Rig / clips | Pose | Thumbnail |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | [Titmouse - Animals](https://sketchfab.com/3d-models/titmouse-animals-6ce2b75341b94f68b9983182c63651c1) | simonustal (Šimon Ustal) | CC BY 4.0 | 15,776 | no | standing, neutral, wings folded | `candidate_thumbs/flycatcher_1_simonustal.jpg` |
| 2 | [Eurasian Robin ( Free download )](https://sketchfab.com/3d-models/eurasian-robin-free-download-1fe1c2ba2c854eaca7703cce3c296b57) | Nestaeric | CC BY 4.0 | 33,298 | rigged, 12 clips | standing, neutral | `candidate_thumbs/flycatcher_2_Nestaeric.jpg` |
| 3 | [White Browed Wagtail](https://sketchfab.com/3d-models/white-browed-wagtail-d06000d813f44a448b374b540bb8f104) | chaitanyak (Chaitanya Krishnan) | CC BY 4.0 | 13,136 | no | standing, neutral | `candidate_thumbs/flycatcher_3_chaitanyak.jpg` |
| 4 | [Sparrow](https://poly.pizza/m/3rTjKefT184) | Poly by Google (Poly Pizza) | CC BY 3.0 | 608 | no | standing, neutral | `candidate_thumbs/flycatcher_4_PolyByGoogle.jpg` |

1. **Recommended.** A great tit, hand-made for #3December. It has a real hand-painted texture (`sýkora.jpg`, 2048
   px). It has a glossy black head and a slim body, which is close to a male paradise flycatcher. Repaint the body
   and cheeks white (or rufous for the knob), and add a short crest. The tail stub is where the ribbon lines attach.
   It has no rig; the engine needs a new armature anyway, as for the tiger.
2. Hand-made by a known bird artist, rigged, with 12 clips (perch, hop, fly and others). It is the best free rigged
   songbird found. The body is plump and round (a robin), so it needs slimming, and all colours must be repainted.
   It is slightly over 30k tris.
3. A slim pied bird from India with a long tail, so the shape and colours are close. **Texture concern:** the author
   says the texture was projected from an eBird / Macaulay Library photo (© Ramesh Desai). The CC BY model license
   may not cover that photo, so repaint the texture before use. It has no rig.
4. A hand-made low-poly sparrow with flat colours. Use it as a blockout only.

Excluded:

- "Great tit" by sinica580 (6,102 tris): the uploader's other birds have Meshy texture names
  (`Sparrow_Stroll_0116163959_texture.png` and others). Probably AI. Comparable hand-made models exist.
- "Blue paradise flycatcher" by itsmerolfzurc, and all MooreLab flycatchers: museum study skins lying flat with tags.
- "Robin_ Bird" by Assets_Animated: the description is store copy. Its source is unclear.
- "Sparrow Raven 9 animations" by prizrakh: from the game Paragon, "free use only with unreal engine".

## 4. Abert's squirrel (`squirrel`)

| # | Title | Author | License | Tris | Rig / clips | Pose | Thumbnail |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | [Squirrel](https://poly.pizza/m/2WqY_AFEn-M) | Poly by Google (Poly Pizza) | CC BY 3.0 | 844 | no | on all fours, tail out | `candidate_thumbs/squirrel_1_PolyByGoogle.jpg` |
| 2 | [Animated Chipmunk](https://sketchfab.com/3d-models/animated-chipmunk-209cfae5e4c647df8fca2691647229ff) | igor-lir | CC BY 4.0 | 23,612 | rigged, 1 clip | sitting upright | `candidate_thumbs/squirrel_2_igor-lir.jpg` |
| 3 | [Red Squirrel](https://sketchfab.com/3d-models/red-squirrel-c5652a1330fd49f992e0b56e9a637ebf) | wattinstitution (The Watt Institution) | CC BY 4.0 | 92,059 | no | taxidermy mount, leaping on a branch with a base | `candidate_thumbs/squirrel_3_wattinstitution.jpg` |
| 4 | [Squirrel V3](https://sketchfab.com/3d-models/squirrel-v3-f6988feef75e42b7acf028cb310407c3) | kaikjorsvik (Kai Kjørsvik) | CC BY 4.0 | 9,880 | no | sitting upright, untextured | `candidate_thumbs/squirrel_4_kaikjorsvik.jpg` |

**Nothing free is good enough for a realistic Abert's squirrel.** No Abert's or tassel-eared squirrel model exists
on any source I searched, free or paid.

1. The best base. It is hand-made, a grey tree squirrel with a bushy tail and correct proportions, and the
   silhouette reads well. It has flat colours, low detail and no ear tufts. Subdivide it, add tall ear tufts (as
   `head.thread` lines or small fins), and paint the rufous back stripe and white belly in the new texture.
2. Realistic anatomy and texture, with one clip. But it is a chipmunk: the tail is thin, the stripes are wrong and the
   texture is only 512 px. Provenance is not stated. The uploader has 8 similar "Animated X" animals, each with one
   512 px texture, which looks like a converted asset set. Check with the author before use.
3. A real specimen scan with real fur colours (a Eurasian red squirrel). The pose is a leap with a branch and a base,
   so it needs cleanup, retopology and re-posing. It is good as a colour and proportion reference.
4. A student game model, sculpted, untextured and slightly stylised. Use it as a fallback blockout only.

Excluded:

- "Eastern gray squirrel" by faerbogdan99: Rodin AI texture names.
- "Curious Squirrel", "Leap of the Red Squirrel" and "Low poly Realistic Squirrel Flying" by rt699448: same AI
  pattern as the langur. Hand-made alternatives exist.
- "Eastern gray squirrel" by animalica: `gltf_embedded` textures and a hunched pose. Probably AI.
- Cartoon squirrels (Squirrel Girl, Sandy, Scrat and others).

Fallback (the owner chooses):

- **Procedural model in Blender** from reference photos. Use candidate 1 as the proportion blockout, and give it the
  same build path as the tiger. At 0.28 m (drawn at twice real size), the silhouette, the tail and the ear tufts
  carry the read, so a simple, well-shaped body is enough.
- **Paid:** no Abert's squirrel was found on Sketchfab Store or Fab. A rigged realistic grey squirrel from a store
  would cost about US$20 to 60 and would still need tufts and a repaint. A commissioned Abert's squirrel, rigged,
  would cost roughly US$250 to 600 (estimate, not a quote).

## 5. Steller's jay (`jay`)

| # | Title | Author | License | Tris | Rig / clips | Pose | Thumbnail |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | [Blue- Jay](https://sketchfab.com/3d-models/blue-jay-6233ad12a9be46e496e27233b9b3b7de) | hendrikReyneke | CC BY 4.0 | 4,444 | no | standing, neutral | `candidate_thumbs/jay_1_hendrikReyneke.jpg` |
| 2 | [Bluejay](https://poly.pizza/m/dWfeVtr7M49) | jeremy (Poly Pizza) | CC BY 3.0 | 884 | no | standing, crest raised | `candidate_thumbs/jay_2_jeremy.jpg` |
| 3 | [Realistic Blue Jay Bird](https://sketchfab.com/3d-models/realistic-blue-jay-bird-04bf7be89b294f32a2d100f9b4d75f7f) | ItsKrish7 | CC BY 4.0 | 20,224 | no | standing, crest raised | `candidate_thumbs/jay_3_ItsKrish7.jpg` |
| 4 | [Blue Jay](https://sketchfab.com/3d-models/blue-jay-6408ce75336142c09e5069145b66180b) | RISDNaturelab (RISD Nature Lab) | CC BY 4.0 | 1,000,000 | no | taxidermy scan, wings spread on a branch | `candidate_thumbs/jay_4_RISDNaturelab.jpg` |

1. **Recommended.** It is hand-made with a real blue jay texture (`Blue-Jay-Color_1.png`, 1024 px). The pose is
   neutral and the count is low. The author made a consistent set of VR animals. The only thumbnail is from the
   front, and the crest looks low there. Plan to sculpt a tall Steller's crest. Recolour the body deep blue and the
   head, crest and breast black. Paint the crest bars in the mask (red).
2. A hand-made low-poly blue jay with a clear raised crest and a good silhouette. It has flat colours. It is a good
   crest-shape reference or blockout.
3. The look and crest are right, but it is **probably AI-generated**: the textures are `gltf_embedded_*`, the feather
   texture is smeared, and the uploader promotes a store and custom work. Hand-made alternatives exist, so it is not
   recommended.
4. A real specimen scan. Use it only as a colour and feather reference: the pose and 1M tris do not suit a base.

Excluded:

- "Eurasian Jay" by sinica580: Meshy texture name `Eurasian_Jay_Illustra_0119115158_texture.png`.
- "Standing magpie bird" by asad.aziz009: Rodin AI, stated in its description.
- MooreLab blue jay and scrub-jay: study skins.
- "Blue Jay" by superthing: a cartoon head only.
- "Cardinal Bird" by techlabs.ddc (1,688 tris): crested, but its provenance is unclear and it has a 512 px texture.
  It is a possible crest-shape reference.

Paid option, if the owner agrees: ["Steller's Jay"](https://sketchfab.com/3d-models/stellers-jay-0d619731baba42d196ade579e48ab591)
by Nestaeric (the same artist as flycatcher candidate 2). It is the exact species, 31,393 tris, rigged with 21 clips.
It is sold on Fab for US$42.99 under the Fab standard license, not CC
(<https://www.fab.com/listings/231b232b-db48-4a60-b7a2-f5e03bdf6501>). Thumbnail:
`candidate_thumbs/jay_paid_Nestaeric.jpg`. The same artist sells a "Blue Jay" on the Sketchfab Store for US$35.99
(30k tris, 16 clips). This is the only model found that matches the species exactly.

## Concerns for the owner

- **Langur:** the only realistic free langur is very likely AI-generated. The tiger already uses an AI-generated
  source (noted in `assets/LICENSES.md`), so this would not be new. But the brief prefers hand-made where one exists,
  and here none does. The alternative is a procedural build.
- **Squirrel:** there is no good free source. Expect to model it, using the Poly by Google squirrel as a blockout.
- **Flycatcher candidate 3:** its texture comes from a copyrighted photo. Repaint it if it is used.
- **Jay:** a paid exact-species model exists (US$42.99). It is non-CC, so it needs the owner's OK under
  `docs/ASSETS.md`.
- WildMesh_3D's popular free bear is a Red Dead Redemption 2 rip. Do not use it, even though it is labelled CC BY.
