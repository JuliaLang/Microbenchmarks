// Implementation of the Julia micro-benchmark suite in V.
//
// matrix_multiply and matrix_statistics link the system BLAS through its
// CBLAS interface, like the C, Rust and Swift implementations in this repo:
//
//	v -prod -o perf perf.v   (requires libopenblas, e.g. `apt install libopenblas-dev`)
module main

#flag -lopenblas

import io
import math
import os
import rand
import strconv
import time

// CBLAS row-major dgemm (order=101, NoTrans=111, Trans=112).
fn C.cblas_dgemm(order int, transa int, transb int, m int, n int, k int, alpha f64, a &f64, lda int, b &f64, ldb int, beta f64, c &f64, ldc int)

const cblas_row_major = 101
const cblas_no_trans = 111
const cblas_trans = 112
const niter = 5

// fibonacci

fn fib(n int) int {
	if n < 2 {
		return n
	}
	return fib(n - 1) + fib(n - 2)
}

// print to file

fn printfd(n int) {
	mut f := os.create('/dev/null') or { panic(err) }
	defer {
		f.close()
	}
	mut w := io.new_buffered_writer(writer: f) or { panic(err) }
	for i in 0 .. n {
		w.write('${i} ${i + 1}\n}'.bytes()) or { panic(err) }
	}
	w.flush() or { panic(err) }
}

// quicksort

fn qsort_kernel(mut a []f64, lo_ int, hi_ int) {
	mut lo := lo_
	hi := hi_
	mut i := lo
	mut j := hi
	for i < hi {
		pivot := a[(lo + hi) / 2]
		for i <= j {
			for a[i] < pivot {
				i++
			}
			for a[j] > pivot {
				j--
			}
			if i <= j {
				a[i], a[j] = a[j], a[i]
				i++
				j--
			}
		}
		if lo < j {
			qsort_kernel(mut a, lo, j)
		}
		lo = i
		j = hi
	}
}

// mandelbrot

fn mandel(zr0 f64, zi0 f64) int {
	maxiter := 80
	mut zr := zr0
	mut zi := zi0
	for n in 0 .. maxiter {
		if zr * zr + zi * zi > 4.0 {
			return n
		}
		zr, zi = zr * zr - zi * zi + zr0, 2.0 * zr * zi + zi0
	}
	return maxiter
}

fn mandelperf() int {
	mut mandel_sum := 0
	// These loops are constructed as such because mandel is very sensitive to
	// its input and this avoids very small floating point issues.
	for re := -20; re <= 5; re++ {
		for im := -10; im <= 10; im++ {
			mandel_sum += mandel(f64(re) / 10.0, f64(im) / 10.0)
		}
	}
	return mandel_sum
}

// pisum

fn pisum() f64 {
	mut sum := 0.0
	mut sink := 0.0
	for _ in 0 .. 500 {
		sum = 0.0
		sink += sum // prevent collapsing the outer loop
		for k := 1.0; k <= 10000.0; k += 1.0 {
			sum += 1.0 / (k * k)
		}
	}
	if sink != 0.0 {
		panic('impossible')
	}
	return sum
}

// small dense helpers on flat row-major buffers, CBLAS-backed

// matmul computes c = a * b for row-major (ar x ac) * (ac x bc) into a new buffer.
fn matmul(a []f64, ar int, ac int, b []f64, bc int) []f64 {
	mut c := []f64{len: ar * bc}
	unsafe {
		C.cblas_dgemm(cblas_row_major, cblas_no_trans, cblas_no_trans, ar, bc, ac, 1.0,
			&a[0], ac, &b[0], bc, 0.0, &c[0], bc)
	}
	return c
}

// gram computes a' * a for a row-major (r x c) matrix.
fn gram(a []f64, r int, c int) []f64 {
	mut out := []f64{len: c * c}
	unsafe {
		C.cblas_dgemm(cblas_row_major, cblas_trans, cblas_no_trans, c, c, r, 1.0, &a[0],
			c, &a[0], c, 0.0, &out[0], c)
	}
	return out
}

fn trace(a []f64, n int) f64 {
	mut s := 0.0
	for i in 0 .. n {
		s += a[i * n + i]
	}
	return s
}

fn mean_std(v []f64) (f64, f64) {
	mut mean := 0.0
	for x in v {
		mean += x
	}
	mean /= f64(v.len)
	mut acc := 0.0
	for x in v {
		d := x - mean
		acc += d * d
	}
	return mean, math.sqrt(acc / f64(v.len - 1))
}

// randmatstat

fn randmatstat(t int) (f64, f64) {
	n := 5
	mut v := []f64{len: t}
	mut w := []f64{len: t}
	for i in 0 .. t {
		mut blocks := [][]f64{cap: 4}
		for _ in 0 .. 4 {
			mut blk := []f64{len: n * n}
			for j in 0 .. blk.len {
				blk[j] = rand.normal(mu: 0.0, sigma: 1.0) or { panic(err) }
			}
			blocks << blk
		}
		// P = [a b c d] as a (n x 4n) row-major matrix.
		mut p := []f64{len: n * 4 * n}
		// Q = [a b; c d] as a (2n x 2n) row-major matrix.
		mut q := []f64{len: 4 * n * n}
		for bi, blk in blocks {
			for r in 0 .. n {
				for c in 0 .. n {
					p[r * 4 * n + bi * n + c] = blk[r * n + c]
					qr := r + (bi / 2) * n
					qc := c + (bi % 2) * n
					q[qr * 2 * n + qc] = blk[r * n + c]
				}
			}
		}
		ptp := gram(p, n, 4 * n)
		ptp2 := matmul(ptp, 4 * n, 4 * n, ptp, 4 * n)
		ptp4 := matmul(ptp2, 4 * n, 4 * n, ptp2, 4 * n)
		qtq := gram(q, 2 * n, 2 * n)
		qtq2 := matmul(qtq, 2 * n, 2 * n, qtq, 2 * n)
		qtq4 := matmul(qtq2, 2 * n, 2 * n, qtq2, 2 * n)
		v[i] = trace(ptp4, 4 * n)
		w[i] = trace(qtq4, 2 * n)
	}
	mv, stdv := mean_std(v)
	mw, stdw := mean_std(w)
	return stdv / mv, stdw / mw
}

// randmatmul

fn randmatmul(n int) []f64 {
	mut a := []f64{len: n * n}
	mut b := []f64{len: n * n}
	for i in 0 .. a.len {
		a[i] = rand.f64()
		b[i] = rand.f64()
	}
	return matmul(a, n, n, b, n)
}

// timing harness (same output contract as the other languages)

fn print_perf(name string, t f64) {
	println('v,${name},${t * 1000.0}')
}

fn timeit(name string, f fn ()) {
	mut tmin := math.inf(1)
	for _ in 0 .. niter {
		t0 := time.sys_mono_now()
		f()
		elapsed := f64(time.sys_mono_now() - t0) / 1e9
		if elapsed < tmin {
			tmin = elapsed
		}
	}
	print_perf(name, tmin)
}

fn main() {
	rand.seed([u32(1), 0])

	n := 20
	if fib(n) != 6765 {
		panic('unexpected value for fib(20)')
	}
	mut fib_acc := [0]
	timeit('recursion_fibonacci', fn [n, mut fib_acc] () {
		fib_acc[0] += fib(n)
	})
	if fib_acc[0] != 6765 * niter {
		panic('fib timing loop was optimized away')
	}

	timeit('parse_integers', fn () {
		for _ in 0 .. 1000 {
			v := rand.u32()
			s := '${v:x}'
			m := strconv.parse_uint(s, 16, 32) or { panic(err) }
			if u32(m) != v {
				panic('incorrect value for m')
			}
		}
	})

	if mandelperf() != 14791 {
		panic('unexpected value for mandelperf')
	}
	mut mandel_acc := [0]
	timeit('userfunc_mandelbrot', fn [mut mandel_acc] () {
		mandel_acc[0] += mandelperf()
	})
	if mandel_acc[0] != 14791 * niter {
		panic('mandelbrot timing loop was optimized away')
	}

	mut lst := []f64{len: 5000}
	for k in 0 .. lst.len {
		lst[k] = rand.f64()
	}
	qsort_kernel(mut lst, 0, lst.len - 1)
	for k in 1 .. lst.len {
		if lst[k] < lst[k - 1] {
			panic('quicksort did not sort')
		}
	}
	timeit('recursion_quicksort', fn () {
		mut l := []f64{len: 5000}
		for k in 0 .. l.len {
			l[k] = rand.f64()
		}
		qsort_kernel(mut l, 0, l.len - 1)
	})

	if math.abs(pisum() - 1.644834071848065) >= 1e-6 {
		panic('pi_sum out of range')
	}
	mut pisum_acc := [0.0]
	timeit('iteration_pi_sum', fn [mut pisum_acc] () {
		pisum_acc[0] += pisum()
	})
	if pisum_acc[0] <= 0.0 {
		panic('pi_sum timing loop was optimized away')
	}

	c1, c2 := randmatstat(1000)
	if !(0.5 < c1 && c1 < 1.0 && 0.5 < c2 && c2 < 1.0) {
		panic('randmatstat out of range: ${c1} ${c2}')
	}
	mut stat_acc := [0.0]
	timeit('matrix_statistics', fn [mut stat_acc] () {
		s1, s2 := randmatstat(1000)
		stat_acc[0] += s1 + s2
	})
	if stat_acc[0] <= 0.0 {
		panic('randmatstat timing loop was optimized away')
	}

	timeit('matrix_multiply', fn () {
		c := randmatmul(1000)
		if c[0] < 0 {
			panic('unexpected negative value')
		}
	})

	timeit('print_to_file', fn () {
		printfd(100000)
	})
}
