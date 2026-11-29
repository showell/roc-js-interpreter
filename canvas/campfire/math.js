// KavaScript's own math: sin, cos, tan, atan2, exp and pow (with the log it
// needs), in typed KavaScript of numbers alone, so a scene computes the same
// digits under node (checked and strip modes) and compiled to wasm, which
// imports no math from its host (Steve, 2026-11-29). They need not match
// node's Math to the last digit: each is accurate to a few units in the
// last place over the ranges the demos use (a spike measured pow on [0, 1]
// to 5.4e-16 relative, and 4.6e-14 over x in [1e-6, 1e6] and y in [-20,
// 20], where y log x magnifies log's error).
//
// kava has no modules yet: a scene's build puts this text in front of the
// scene's own (canvas/campfire/kava_check.shale), and strip mode writes it
// as the classic script canvas/campfire/math.js that campfire.js runs
// beside (kava/README.md, "A stopgap library").
//
// Each function reduces its argument to a small range by an identity, then
// sums a polynomial: exp by powers of two (x - k ln 2), log by powers of
// two and 2 atanh(s), sin and cos by multiples of pi/2, tan as sin over cos,
// atan by 1/x and pi/6 steps, atan2 from atan by quadrant.

const MATH_LN2_HI = 0.6931471803691238;
const MATH_LN2_LO = 1.9082149292705877e-10;
const MATH_LN2 = 0.6931471805599453;
const MATH_PIO2_HI = 1.5707963267341256;
const MATH_PIO2_LO = 6.077100506506192e-11;
const MATH_PI = 3.141592653589793;
const MATH_PIO2 = 1.5707963267948966;
const MATH_PIO6 = 0.5235987755982989;
const MATH_SQRT3 = 1.7320508075688772;

// 2^k for a whole k, by squaring.
function math_two_to(k) {
	let base = 2;
	let n = k;
	if (n < 0) {
		base = 0.5;
		n = -n;
	}
	let out = 1;
	while (n > 0) {
		if (n % 2 === 1) out = out * base;
		base = base * base;
		n = Math.floor(n / 2);
	}
	return out;
}

// e^x: x = k ln 2 + r with |r| <= ln 2 / 2, e^r by Taylor to r^13 / 13!.
function math_exp(x) {
	if (x !== x) return x;
	if (x > 709.78) return Infinity;
	if (x < -745.2) return 0;
	const k = Math.round(x / MATH_LN2);
	const r = (x - k * MATH_LN2_HI) - k * MATH_LN2_LO;
	let term = 1;
	let sum = 1;
	let i = 1;
	while (i <= 13) {
		term = term * r / i;
		sum = sum + term;
		i = i + 1;
	}
	return sum * math_two_to(k);
}

// The natural log: x = m 2^e with m in [sqrt(1/2), sqrt(2)), log m as
// 2 atanh((m - 1) / (m + 1)) to the 25th power.
function math_log(x) {
	if (x !== x) return x;
	if (x < 0) return NaN;
	if (x === 0) return -Infinity;
	if (x === Infinity) return Infinity;
	let m = x;
	let e = 0;
	while (m >= 4294967296) {
		m = m / 4294967296;
		e = e + 32;
	}
	while (m < 2.3283064365386963e-10) {
		m = m * 4294967296;
		e = e - 32;
	}
	while (m >= 1.4142135623730951) {
		m = m / 2;
		e = e + 1;
	}
	while (m < 0.7071067811865476) {
		m = m * 2;
		e = e - 1;
	}
	const s = (m - 1) / (m + 1);
	const s2 = s * s;
	let power = s;
	let sum = s;
	let n = 3;
	while (n <= 25) {
		power = power * s2;
		sum = sum + power / n;
		n = n + 2;
	}
	return 2 * sum + e * MATH_LN2;
}

// x^y as e^(y log x); a negative x takes a whole y alone.
function math_pow(x, y) {
	if (y === 0) return 1;
	if (x !== x || y !== y) return NaN;
	if (x === 0) {
		if (y > 0) return 0;
		return Infinity;
	}
	if (x < 0) {
		if (Math.floor(y) !== y) return NaN;
		const magnitude = math_exp(y * math_log(-x));
		if (y % 2 === 0) return magnitude;
		return -magnitude;
	}
	return math_exp(y * math_log(x));
}

// sin r for |r| <= pi/4, Taylor to r^17.
function math_sin_near(r) {
	const r2 = r * r;
	let term = r;
	let sum = r;
	let n = 2;
	while (n <= 16) {
		term = -term * r2 / (n * (n + 1));
		sum = sum + term;
		n = n + 2;
	}
	return sum;
}

// cos r for |r| <= pi/4, Taylor to r^18.
function math_cos_near(r) {
	const r2 = r * r;
	let term = 1;
	let sum = 1;
	let n = 1;
	while (n <= 17) {
		term = -term * r2 / (n * (n + 1));
		sum = sum + term;
		n = n + 2;
	}
	return sum;
}

// sin x or cos x (`shift` 0 or 1 quarter turns): x = k pi/2 + r, the
// quadrant k + shift picking the kernel and the sign.
function math_turned(x, shift) {
	if (x !== x || x === Infinity || x === -Infinity) return NaN;
	const k = Math.round(x / MATH_PIO2);
	const r = (x - k * MATH_PIO2_HI) - k * MATH_PIO2_LO;
	const turns = k + shift;
	const quadrant = turns - 4 * Math.floor(turns / 4);
	if (quadrant === 0) return math_sin_near(r);
	if (quadrant === 1) return math_cos_near(r);
	if (quadrant === 2) return -math_sin_near(r);
	return -math_cos_near(r);
}

function math_sin(x) {
	return math_turned(x, 0);
}

function math_cos(x) {
	return math_turned(x, 1);
}

function math_tan(x) {
	return math_sin(x) / math_cos(x);
}

// atan x: by atan x = pi/2 - atan(1/x) past 1, and atan x = pi/6 +
// atan((x sqrt 3 - 1) / (x + sqrt 3)) past tan(pi/12), then its series.
function math_atan(x) {
	if (x !== x) return x;
	if (x < 0) return -math_atan(-x);
	if (x > 1) return MATH_PIO2 - math_atan(1 / x);
	if (x > 0.2679491924311227) return MATH_PIO6 + math_atan((x * MATH_SQRT3 - 1) / (x + MATH_SQRT3));
	const x2 = x * x;
	let power = x;
	let sum = x;
	let n = 3;
	let sign = -1;
	while (n <= 41) {
		power = power * x2;
		sum = sum + sign * power / n;
		sign = -sign;
		n = n + 2;
	}
	return sum;
}

// atan2(y, x): atan(y / x), moved by pi into the quadrant of (x, y).
function math_atan2(y, x) {
	if (x !== x || y !== y) return NaN;
	if (x > 0) return math_atan(y / x);
	if (x < 0) {
		if (y >= 0) return math_atan(y / x) + MATH_PI;
		return math_atan(y / x) - MATH_PI;
	}
	if (y > 0) return MATH_PIO2;
	if (y < 0) return -MATH_PIO2;
	return 0;
}
