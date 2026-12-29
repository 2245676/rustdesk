// The event contains only the display index. Until Flutter borrows the pointer,
// it can consume a newer frame of the same layout through the original event.
#[derive(Clone, Default)]
pub(crate) struct Pending(Option<(usize, usize)>);

impl Pending {
    pub(crate) fn new(w: usize, h: usize) -> Self {
        Self((w != 0 && h != 0).then_some((w, h)))
    }

    pub(crate) fn borrow(&mut self, bytes: &[u8]) -> *const u8 {
        self.0 = None;
        bytes.as_ptr()
    }

    pub(crate) fn replace_unread(
        &mut self,
        current: &mut Vec<u8>,
        next: &mut Vec<u8>,
        size: (usize, usize),
    ) {
        // Size and pointer are separate FFI reads. Never change the byte count.
        if self.0 == Some(size) && current.len() == next.len() {
            std::mem::swap(current, next);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn latest_picture_until_pointer_is_borrowed() {
        let mut frame = Pending::new(1, 1);
        let mut data = vec![1; 4];
        frame.replace_unread(&mut data, &mut vec![2; 4], (1, 1));
        let ptr = frame.borrow(&data);
        frame.replace_unread(&mut data, &mut vec![3; 4], (1, 1));
        assert_eq!(data, [2; 4]);
        assert_eq!(ptr, data.as_ptr());
    }

    #[test]
    fn incompatible_frames_do_not_replace_announced_pixels() {
        let mut frame = Pending::new(1, 2);
        let mut data = vec![1; 8];
        frame.replace_unread(&mut data, &mut vec![2; 8], (2, 1));
        frame.replace_unread(&mut data, &mut vec![3; 4], (1, 2));
        assert_eq!(data, [1; 8]);
    }
}
