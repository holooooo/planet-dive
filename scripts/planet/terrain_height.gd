class_name TerrainHeight
extends RefCounted
## Seeded, pure, thread-safe planet height function.
## Everything is derived from `seed_value` through a RandomNumberGenerator, so the
## same seed gives the same planet on every machine. Heights are metres above `radius`.

const MAX_HEIGHT := 3500.0

## Recording-only knobs (defaults = normal gameplay, bit-identical).
## octave_limit > 0 caps every noise's fractal octaves (--octaves=N). For N < 5 the high-frequency
## `_hills` / `_detail` contributions are also scaled down so stages 1-2 read as clearly smoother
## (hills x clamp((N-1)/4), detail x clamp((N-1)/5): N=1 -> 0/0, N=3 -> 0.5/0.4, N>=5 -> 1/1).
static var octave_limit := 0

var seed_value := 0
var bump := 1.0                ## recording: multiplies the final height (and planet sea level), 1 = normal
## per-noise amplitude compensation when octaves are limited (see _comp); all 1.0 normally
var _kwarp := _comp(2)
var _kcont := _comp(5)
var _kmmask := _comp(2)
var _kridge := _comp(6)
var _kplat := _comp(2)
var _khills := _comp(5)
var _kdetail := _comp(6)
var _kmoist := _comp(2)
var _hills_scale := 1.0
var _detail_scale := 1.0
var radius := 40000.0
var sea_level := 0.0           ## >0: ocean surface at that height; 0: dry planet (no water)

var _warp: FastNoiseLite
var _cont: FastNoiseLite
var _mmask: FastNoiseLite
var _ridge: FastNoiseLite
var _plat: FastNoiseLite
var _hills: FastNoiseLite
var _detail: FastNoiseLite
var _moist: FastNoiseLite

var _warp_amp := 0.1
var _cont_bias := 0.0
var _mask_lo := 0.0
var _mask_hi := 0.4
var _mount_amp := 2600.0
var _plat_step := 240.0
var _plat_strength := 0.8
var _o1 := Vector3.ZERO
var _o2 := Vector3.ZERO
var _o3 := Vector3.ZERO


func _init(s: int = 1, r: float = 40000.0) -> void:
	seed_value = s
	radius = r
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(s) ^ 0x0A11CE
	_warp_amp = rng.randf_range(0.06, 0.16)
	_cont_bias = rng.randf_range(-0.16, 0.22)
	_mask_lo = rng.randf_range(-0.15, 0.1)
	_mask_hi = _mask_lo + rng.randf_range(0.3, 0.5)
	_mount_amp = rng.randf_range(1900.0, 3000.0)
	_plat_step = rng.randf_range(160.0, 340.0)
	_plat_strength = rng.randf_range(0.5, 0.9)
	sea_level = rng.randf_range(35.0, 110.0) if rng.randf() < 0.6 else 0.0
	_o1 = Vector3(rng.randf_range(-9, 9), rng.randf_range(-9, 9), rng.randf_range(-9, 9))
	_o2 = Vector3(rng.randf_range(-9, 9), rng.randf_range(-9, 9), rng.randf_range(-9, 9))
	_o3 = Vector3(rng.randf_range(-9, 9), rng.randf_range(-9, 9), rng.randf_range(-9, 9))
	var fv := rng.randf_range(0.85, 1.2)
	if octave_limit > 0:
		_hills_scale = clampf((octave_limit - 1) / 4.0, 0.0, 1.0)
		_detail_scale = clampf((octave_limit - 1) / 5.0, 0.0, 1.0)
	_warp = _mk(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 2.5 * fv, 2, rng.randi(), FastNoiseLite.FRACTAL_FBM)
	_cont = _mk(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 1.1 * fv, 5, rng.randi(), FastNoiseLite.FRACTAL_FBM)
	_mmask = _mk(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 1.8 * fv, 2, rng.randi(), FastNoiseLite.FRACTAL_FBM)
	_ridge = _mk(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 5.0 * fv, 6, rng.randi(), FastNoiseLite.FRACTAL_RIDGED)
	_plat = _mk(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 3.0 * fv, 2, rng.randi(), FastNoiseLite.FRACTAL_FBM)
	_hills = _mk(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 18.0 * fv, 5, rng.randi(), FastNoiseLite.FRACTAL_FBM)
	_detail = _mk(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 150.0, 6, rng.randi(), FastNoiseLite.FRACTAL_FBM)
	_moist = _mk(FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 7.0, 2, rng.randi(), FastNoiseLite.FRACTAL_FBM)


## FastNoiseLite normalises by the sum of its octave amplitudes, so a plain octave cut would also
## amplify the surviving octaves. Multiplying by sum(first N amps)/sum(all amps) makes the limited
## noise exactly the first N terms of the full one (same mountains, less fine detail). 1.0 when unlimited.
static func _comp(oct: int) -> float:
	if octave_limit <= 0 or octave_limit >= oct:
		return 1.0
	return (1.0 - pow(0.5, octave_limit)) / (1.0 - pow(0.5, oct))


func _mk(type: int, freq: float, oct: int, sd: int, fractal: int) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.noise_type = type
	n.frequency = freq
	n.seed = sd
	n.fractal_type = fractal
	n.fractal_octaves = mini(oct, octave_limit) if octave_limit > 0 else oct
	n.fractal_lacunarity = 2.0
	n.fractal_gain = 0.5
	return n




## Terrain height in metres above `radius` for a unit direction.
func height(d: Vector3) -> float:
	var p := d + Vector3(_warp.get_noise_3dv(d + _o1) * _kwarp, _warp.get_noise_3dv(d + _o2) * _kwarp, _warp.get_noise_3dv(d + _o3) * _kwarp) * _warp_amp
	var c := _cont.get_noise_3dv(p) * _kcont + _cont_bias
	var land := smoothstep(-0.10, 0.10, c)          # 0 ocean floor .. 1 land
	var inland := smoothstep(0.05, 0.55, c)         # 0 coast .. 1 deep inland
	var h := lerpf(-450.0, 25.0, land) + inland * 260.0
	# mountains: ridged noise inside mask regions, far enough from the coast
	var mm := smoothstep(_mask_lo, _mask_hi, _mmask.get_noise_3dv(p) * _kmmask) * smoothstep(0.02, 0.3, c)
	if mm > 0.001:
		var r := clampf(_ridge.get_noise_3dv(p) * _kridge * 0.5 + 0.5, 0.0, 1.0)
		h += pow(r, 1.5) * mm * _mount_amp
	# plateaus: soft terraces on land
	var pm := smoothstep(0.1, 0.5, _plat.get_noise_3dv(p) * _kplat) * inland * _plat_strength
	if pm > 0.001:
		var t := h / _plat_step
		var f := t - floorf(t)
		var terr := (floorf(t) + smoothstep(0.3, 0.7, f)) * _plat_step
		h = lerpf(h, terr, pm)
	if sea_level <= 0.0:
		h = maxf(h, 10.0)                           # dry planet: ocean basins become plains
	# rolling hills + fine detail (weaker on the sea floor)
	var lw := 0.25 + 0.75 * land
	if _hills_scale > 0.0:
		h += _hills.get_noise_3dv(d) * _khills * 110.0 * lw * (0.4 + 0.6 * inland) * _hills_scale
	if _detail_scale > 0.0:
		h += _detail.get_noise_3dv(d) * _kdetail * 9.0 * lw * _detail_scale
	h = clampf(h, -900.0, MAX_HEIGHT)
	return h * bump if bump != 1.0 else h


## Low-frequency vegetation moisture in about [-1, 1]; > 0.1 means forest.
func moisture(d: Vector3) -> float:
	return _moist.get_noise_3dv(d) * _kmoist
