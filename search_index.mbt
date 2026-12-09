///|
// A 128-bit open-addressed index. Zero in ids means an empty bucket.
priv struct SearchIndex {
  mut low : FixedArray[UInt64]
  mut high : FixedArray[UInt64]
  mut ids : FixedArray[Int32]
  mut size : Int32
}

///|
fn SearchIndex::new() -> SearchIndex {
  {
    low: FixedArray::make(64, 0UL),
    high: FixedArray::make(64, 0UL),
    ids: FixedArray::make(64, 0),
    size: 0,
  }
}

///|
fn SearchIndex::bucket(
  self : SearchIndex,
  low : UInt64,
  high : UInt64,
) -> Int32 {
  let mask = self.ids.length() - 1
  let hash = (low ^ (high >> 32)) * 0x9e3779b97f4a7c15UL
  let mut slot = (hash ^ (hash >> 32)).to_int() & mask
  while self.ids[slot] != 0 &&
        (self.low[slot] != low || self.high[slot] != high) {
    slot = (slot + 1) & mask
  }
  slot
}

///|
fn SearchIndex::get(self : SearchIndex, fp : (UInt64, UInt64)) -> Int32? {
  let id = self.ids[self.bucket(fp.0, fp.1)]
  if id == 0 {
    None
  } else {
    Some(id - 1)
  }
}

///|
fn SearchIndex::set_at(
  self : SearchIndex,
  slot : Int32,
  low : UInt64,
  high : UInt64,
  id : Int32,
) -> Unit {
  self.low[slot] = low
  self.high[slot] = high
  self.ids[slot] = id
}

///|
fn SearchIndex::insert(
  self : SearchIndex,
  slot : Int32,
  fp : (UInt64, UInt64),
  id : Int32,
) -> Unit {
  self.set_at(slot, fp.0, fp.1, id + 1)
  self.size += 1
  if self.size >= self.ids.length() - self.ids.length() / 4 {
    let old_low = self.low
    let old_high = self.high
    let old_ids = self.ids
    let capacity = old_ids.length() * 2
    self.low = FixedArray::make(capacity, 0UL)
    self.high = FixedArray::make(capacity, 0UL)
    self.ids = FixedArray::make(capacity, 0)
    for i, entry in old_ids {
      if entry != 0 {
        let low = old_low[i]
        let high = old_high[i]
        self.set_at(self.bucket(low, high), low, high, entry)
      }
    }
  }
}
