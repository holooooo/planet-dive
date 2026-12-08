class_name Autopilot
extends RefCounted
## Deterministic scripted flights. The whole path is precomputed once per seed into a table
## (60 Hz) and sample(t) is a pure function of t afterwards.
## "dive": orbit -> atmosphere -> skim/bank over a mountain ridge at ~300 m -> land in a meadow.
## "ground": slow low flight over hills. Positions are planet-local.

const DIVE_SECONDS := 45.0
const GROUND_SECONDS := 30.0
const STEP := 1.0 / 60.0
const START_ALT := 80000.0
const LAND_CLEARANCE := 2.2
const VIEW_PITCH := -1.38           ## nose-down attitude used in orbit so the planet is centred

var duration := DIVE_SECONDS
var landing_dir := Vector3.UP
var ridge_dir := Vector3.UP
var mode := "dive"

# outputs of sample()
var s_pos := Vector3.ZERO
var s_basis := Basis.IDENTITY
var s_agl := 0.0
var s_boost := 0.0

var _planet: Planet
var _R := 40000.0
var _wp: Array[Vector3] = []
var _wt := PackedFloat32Array()
var _wq := PackedFloat32Array()
var _tang: Array[Vector3] = []
var _mt := PackedFloat32Array()      # dq/dt at knots
var _pos := PackedVector3Array()
var _quat: Array[Quaternion] = []
var _agl := PackedFloat32Array()
var _boost := PackedFloat32Array()


func build(p: Planet, shot: String) -> void:
	_planet = p
	_R = p.radius
	mode = "ground" if shot == "ground" else "dive"
	duration = GROUND_SECONDS if mode == "ground" else DIVE_SECONDS
	_find_site()
	_make_waypoints()
	_build_table()


# ------------------------------------------------------------ site selection

static func _move(p: Vector3, t: Vector3, ang: float) -> Vector3:
	return (p * cos(ang) + t * sin(ang)).normalized()


static func _tangent_at(p: Vector3, ang: float) -> Vector3:
	var ref := Vector3.RIGHT if absf(p.x) < 0.9 else Vector3.UP
	var a := ref.cross(p).normalized()
	var b := p.cross(a)
	return a * cos(ang) + b * sin(ang)


func _find_site() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(_planet.seed) ^ 0x1A4D
	var sea := _planet.sea_level
	var lo := sea + 25.0 if sea > 0.0 else 15.0
	var hi := lo + 450.0
	var best_score := -INF
	var best_l := Vector3.ZERO
	var best_m := Vector3.ZERO
	for pass_i in 2:
		for k in 500:
			var d := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
			var h := _planet.height_at(d)
			if h < lo or h > hi:
				continue
			var hmin := h
			var hmax := h
			for s in 4:
				var dd := _move(d, _tangent_at(d, s * PI * 0.5 + 0.4), 90.0 / _R)
				var hh := _planet.height_at(dd)
				hmin = minf(hmin, hh)
				hmax = maxf(hmax, hh)
			var rough := hmax - hmin
			var meadow := _planet.terrain.moisture(d) < 0.15
			if pass_i == 0 and (rough > 14.0 or not meadow):
				continue
			var rh := -INF
			var rd := d
			for ring in [0.05, 0.075]:
				for s in 24:
					var dd := _move(d, _tangent_at(d, s * TAU / 24.0), ring)
					var hh := _planet.height_at(dd)
					if hh > rh:
						rh = hh
						rd = dd
			var score := rh - h - rough * 4.0
			if score > best_score:
				best_score = score
				best_l = d
				best_m = rd
		if best_score > -INF:
			break
	if best_score == -INF:      # degenerate planet: just use anything
		best_l = Vector3(0.3, 0.8, 0.5).normalized()
		best_m = _move(best_l, _tangent_at(best_l, 0.5), 0.06)
	landing_dir = best_l
	ridge_dir = best_m


func _make_waypoints() -> void:
	var L := landing_dir
	var M := ridge_dir
	var e1 := (M - L)
	e1 = (e1 - M * M.dot(e1)).normalized()
	var e2 := M.cross(e1)
	_wp.clear()
	if mode == "dive":
		var B := _move(M, (-e1 * 0.3 + e2).normalized(), 0.07)
		var W := _move(M, (-e2 - e1 * 0.7).normalized(), 0.05)
		var rng := RandomNumberGenerator.new()
		rng.seed = hash(_planet.seed) ^ 0x77AB
		var az := _tangent_at(B, rng.randf() * TAU)
		var Am := _move(B, az, 0.09)
		var A := _move(B, az, 0.26)
		_wp = [A, Am, B, M, W, L]
		_wt = PackedFloat32Array([0.0, 15.0, 26.0, 32.0, 36.0, 45.0])
	else:
		var mid := (L + M).normalized()
		_wp = [L, mid, M]
		_wt = PackedFloat32Array([0.0, 15.0, 30.0])
	var n := _wp.size()
	_wq.resize(n)
	for i in n:
		_wq[i] = i
	_tang.clear()
	for i in n:
		var a := _wp[maxi(i - 1, 0)]
		var b := _wp[mini(i + 1, n - 1)]
		_tang.append((b - a).normalized())
	# monotone time -> parameter mapping (Hermite, zero end slope for the dive landing)
	_mt.resize(n)
	for i in n:
		if i == 0:
			_mt[i] = 1.0 / (_wt[1] - _wt[0])
		elif i == n - 1:
			_mt[i] = 0.0 if mode == "dive" else 1.0 / (_wt[i] - _wt[i - 1])
		else:
			_mt[i] = 2.0 / (_wt[i + 1] - _wt[i - 1])


# ------------------------------------------------------------ path functions

func _q_at(t: float) -> float:
	t = clampf(t, 0.0, duration)
	var n := _wt.size()
	var k := 0
	while k < n - 2 and t > _wt[k + 1]:
		k += 1
	var dt := _wt[k + 1] - _wt[k]
	var u := (t - _wt[k]) / dt
	var u2 := u * u
	var u3 := u2 * u
	return (2 * u3 - 3 * u2 + 1) * k + (u3 - 2 * u2 + u) * dt * _mt[k] + (-2 * u3 + 3 * u2) * (k + 1) + (u3 - u2) * dt * _mt[k + 1]


func _seg(q: float) -> Array:
	var n := _wp.size()
	var k := clampi(int(floorf(q)), 0, n - 2)
	return [k, q - k]


func _dir_q(q: float) -> Vector3:
	var s := _seg(q)
	var k: int = s[0]
	var u: float = s[1]
	var p0 := _wp[k]
	var p1 := _wp[k + 1]
	var ln := p0.distance_to(p1)
	var m0 := _tang[k] * ln
	var m1 := _tang[k + 1] * ln
	var u2 := u * u
	var u3 := u2 * u
	return (p0 * (2 * u3 - 3 * u2 + 1) + m0 * (u3 - 2 * u2 + u) + p1 * (-2 * u3 + 3 * u2) + m1 * (u3 - u2)).normalized()


func _tan_q(q: float) -> Vector3:
	var s := _seg(q)
	var k: int = s[0]
	var u: float = s[1]
	var p0 := _wp[k]
	var p1 := _wp[k + 1]
	var ln := p0.distance_to(p1)
	var m0 := _tang[k] * ln
	var m1 := _tang[k + 1] * ln
	var u2 := u * u
	return p0 * (6 * u2 - 6 * u) + m0 * (3 * u2 - 4 * u + 1) + p1 * (-6 * u2 + 6 * u) + m1 * (3 * u2 - 2 * u)


func _clearance(t: float) -> float:
	if mode == "ground":
		return 45.0
	if t <= 26.0:
		var e := smoothstep(0.0, 1.0, t / 26.0)
		return exp(lerpf(log(START_ALT), log(450.0), e))
	if t <= 37.0:
		return lerpf(450.0, 300.0, smoothstep(26.0, 37.0, t))
	var f := clampf((t - 37.0) / 8.0, 0.0, 1.0)
	f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0)
	return lerpf(300.0, LAND_CLEARANCE, f)


func _land_blend(t: float) -> float:
	return smoothstep(36.0, 42.0, t) if mode == "dive" else 0.0


func _boost_at(t: float) -> float:
	if mode == "ground":
		return 0.0
	return smoothstep(21.0, 26.0, t) * (1.0 - smoothstep(33.0, 38.0, t))


# ------------------------------------------------------------ table

static func _maxpool(a: PackedFloat32Array, half: int) -> PackedFloat32Array:
	var n := a.size()
	var o := PackedFloat32Array()
	o.resize(n)
	for k in n:
		var m := -INF
		for j in range(maxi(k - half, 0), mini(k + half, n - 1) + 1):
			m = maxf(m, a[j])
		o[k] = m
	return o


static func _blur(a: PackedFloat32Array, half: int, passes: int) -> PackedFloat32Array:
	var n := a.size()
	var cur := a
	for _p in passes:
		var o := PackedFloat32Array()
		o.resize(n)
		for k in n:
			var lo := maxi(k - half, 0)
			var hi := mini(k + half, n - 1)
			var s := 0.0
			for j in range(lo, hi + 1):
				s += cur[j]
			o[k] = s / (hi - lo + 1)
		cur = o
	return cur


func _build_table() -> void:
	var n := int(ceil(duration / STEP)) + 1
	var d := PackedVector3Array()
	var hd := PackedVector3Array()
	var h := PackedFloat32Array()
	d.resize(n)
	hd.resize(n)
	h.resize(n)
	for k in n:
		var t := minf(k * STEP, duration)
		var q := _q_at(t)
		var dv := _dir_q(q)
		d[k] = dv
		h[k] = _planet.height_at(dv)
		var tv := _tan_q(q)
		var hv := tv - dv * dv.dot(tv)
		hd[k] = hv.normalized() if hv.length() > 1e-9 else (hd[k - 1] if k > 0 else _tangent_at(dv, 0.0))
	var pool := int((0.8 if mode == "dive" else 0.5) / STEP)
	var hp := _blur(_maxpool(h, pool), int(0.6 / STEP), 2)
	var hb := _blur(h, 3, 1)
	var r := PackedFloat32Array()
	r.resize(n)
	_pos.resize(n)
	_agl.resize(n)
	_boost.resize(n)
	for k in n:
		var t := minf(k * STEP, duration)
		var base := lerpf(hp[k], hb[k], _land_blend(t))
		r[k] = _R + base + _clearance(t)
		_pos[k] = d[k] * r[k]
		_agl[k] = r[k] - _R - h[k]
		_boost[k] = _boost_at(t)
	# attitude: pitch from climb/dive angle (blended to a planet-facing pitch in orbit), roll from yaw rate
	var pitch := PackedFloat32Array()
	var yawr := PackedFloat32Array()
	pitch.resize(n)
	yawr.resize(n)
	var l6000 := log(6000.0)
	var l70000 := log(70000.0)
	for k in n:
		var k0 := maxi(k - 1, 0)
		var k1 := mini(k + 1, n - 1)
		var drdt := (r[k1] - r[k0]) / ((k1 - k0) * STEP)
		var vh := (d[k1] - d[k0]).length() / ((k1 - k0) * STEP) * r[k]
		var spd := sqrt(drdt * drdt + vh * vh)
		var mp := clampf(atan2(drdt, vh), -1.2, 0.9) * smoothstep(0.5, 6.0, spd)
		var wv := smoothstep(l6000, l70000, log(maxf(_agl[k], 1.0)))
		pitch[k] = lerpf(mp, VIEW_PITCH, wv)
		var ka := maxi(k - 3, 0)
		var kb := mini(k + 3, n - 1)
		yawr[k] = hd[ka].signed_angle_to(hd[kb], d[k]) / maxf((kb - ka) * STEP, 1e-4)
	pitch = _blur(pitch, int(0.4 / STEP), 2)
	yawr = _blur(yawr, int(0.35 / STEP), 2)
	_quat.clear()
	for k in n:
		var up := d[k]
		var p := pitch[k]
		var fwd := hd[k] * cos(p) + up * sin(p)
		var up0 := up * cos(p) - hd[k] * sin(p)
		var right := fwd.cross(up0).normalized()
		var wv := smoothstep(l6000, l70000, log(maxf(_agl[k], 1.0)))
		var roll := clampf(-yawr[k] * 2.2, -0.75, 0.75) * (1.0 - 0.7 * wv)
		var b := Basis(right, up0, -fwd).orthonormalized()
		b = Basis(fwd, roll) * b
		_quat.append(Quaternion(b.orthonormalized()))


## Pure function of t (after build()). Fills s_pos / s_basis / s_agl / s_boost.
func sample(t: float) -> void:
	t = clampf(t, 0.0, duration)
	var f := t / STEP
	var n := _pos.size()
	var k := mini(int(f), n - 2)
	var u := f - k
	var p0 := _pos[maxi(k - 1, 0)]
	var p1 := _pos[k]
	var p2 := _pos[k + 1]
	var p3 := _pos[mini(k + 2, n - 1)]
	# Catmull-Rom relative to p1 (keeps float32 precision)
	var a := p0 - p1
	var c := p2 - p1
	var e := p3 - p1
	s_pos = p1 + 0.5 * u * ((c - a) + u * ((2.0 * a + 4.0 * c - e) + u * (-a - 3.0 * c + e)))
	s_basis = Basis(_quat[k].slerp(_quat[k + 1], u))
	s_agl = lerpf(_agl[k], _agl[k + 1], u)
	s_boost = lerpf(_boost[k], _boost[k + 1], u)
