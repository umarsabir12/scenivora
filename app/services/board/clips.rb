module Board
  # A teaching board's scenes at render time: each scene's clip, its pieces drawn on the words that cue
  # them in the voice (Captions::WordTimings, the voice's own word times where it has them).
  class Clips
    def initialize(project, scenes, voice, ffmpeg)
      @scenes = scenes
      @layout = Storyboard.layout(project, scenes)
      @animator = Animator.new(@layout, ffmpeg: ffmpeg)
      @words = Captions::WordTimings.new(voice, project.latest_script).words
    end

    def clip(index, frames, fps, path)
      scene = @scenes[index]
      pieces = @layout.for_scene(index)
      cues = Plan.scene(scene.plan.to_h["board"]).pieces
      starts = Cues.starts(pieces.map { |piece| cues[piece.index]&.cue }, pieces.map(&:duration), words_of(scene), frames.to_f / fps)
      @animator.clip(index, starts, frames, fps, path)
    end

    private
      # The scene's words, timed from its start.
      def words_of(scene)
        @words.select { |word| word.start_ms >= scene.start_ms && word.start_ms < scene.end_ms }
              .map { |word| [ word.text, word.start_ms - scene.start_ms, word.end_ms - scene.start_ms ] }
      end
  end
end
