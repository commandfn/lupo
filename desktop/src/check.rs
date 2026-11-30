//! Test-only random inputs for the property tests (xorshift; no extra dependency).

pub struct Rng(u64);

impl Rng {
    pub fn new(seed: u64) -> Self {
        Self(seed.max(1))
    }

    pub fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0
    }

    pub fn below(&mut self, n: usize) -> usize {
        (self.next() % n.max(1) as u64) as usize
    }

    pub fn pick<'a, T>(&mut self, items: &'a [T]) -> &'a T {
        &items[self.below(items.len())]
    }

    pub fn coin(&mut self) -> bool {
        self.next() & 1 == 1
    }

    /// Strings biased toward the characters that break things: separators, dots, dashes,
    /// quotes, control characters, newlines and non-ASCII.
    pub fn string(&mut self, max: usize) -> String {
        const NASTY: &[char] = &[
            '/', '\\', '.', '-', ':', '*', '?', '"', '<', '>', '|', ' ', '\n', '\r', '\t', '\0', '=', '%', '@', 'f',
            '1', '7', 'é', 'ệ', '日', '🎵', '\u{202e}', 'a', 'Z', '_',
        ];
        (0..self.below(max + 1)).map(|_| *self.pick(NASTY)).collect()
    }
}

/// Runs `f` on many seeds; a failure names the seed so it can be replayed.
pub fn cases(n: u64, mut f: impl FnMut(&mut Rng)) {
    for seed in 1..=n {
        let mut rng = Rng::new(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15));
        let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| f(&mut rng)));
        if let Err(e) = result {
            eprintln!("property failed for seed {seed}");
            std::panic::resume_unwind(e);
        }
    }
}
