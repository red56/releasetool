# frozen_string_literal: true

require "thor"
require "releasetool"
require "releasetool/release"
require "releasetool/util"
require "releasetool/version"
require "shellwords"

class Release < Thor
  include Releasetool::Util

  desc "init (VERSION)", <<-END
    Generate the optional hooks file, or start the first release if given a version.
  END

  def init(version = nil)
    return config.generate unless version

    tags = `git tag --merged HEAD`
    raise Thor::Error, "Commit your changes before starting the first release." unless $CHILD_STATUS.success?
    raise Thor::Error, "Already tagged. Use release start instead." unless tags.empty?

    start_release(version, nil)
  end

  # ========================

  desc "list", <<-END
    show a list of tags ordered by date (just a git listing).
  END

  def list
    system("git for-each-ref --sort='*authordate' --format='%(taggerdate:short) | %(tag) | %(contents)' refs/tags")
  end

  # ========================

  desc "latest", <<-END
    output the latest version (tag)
  END

  def latest
    puts previous_version
  end

  # ========================

  desc "log", <<-END
    output the latest version (tag)
  END

  def log(*args)
    extra = " #{args.join(' ')}" if args.length.positive?
    guarded_system("git log #{previous_version}..#{extra}")
  end

  # ========================

  method_option :since, type: :string, desc: "since commit_ref (or will use most recent tag)", required: false,
                        aliases: "s"
  method_option :edit, type: :boolean, desc: "edit", required: false, aliases: "e"
  method_option :minor, type: :boolean, desc: "minor version", required: false, default: false

  desc "start (NEW_VERSION)", <<-END
    Start a release by doing a prepare, and storing the target release in #{RELEASE_MARKER_FILE}.
  END

  def start(specified_version = nil)
    start_release(specified_version, previous_version)
  end

  # lower case: GitHub Actions skips a push only for the exact, lower-case marker
  DEFAULT_COMMIT_MESSAGE = "preparing for release [ci skip]"
  desc "commit (NEW_VERSION)", <<-END
      Commit release and version identifier to git with message '#{DEFAULT_COMMIT_MESSAGE}'.
      If no version given, it will use the version stored by release start
  END

  method_option :edit, type: :boolean, desc: "release commit --edit allows you to edit, or --no-edit (default) which allows you to just skip", aliases: "e", default: false
  method_option :after, type: :boolean, desc: " --after (only do after -- needed for when after fails first time);  --no-after (only do the standard); default is do both", default: "default", check_default_type: false

  def commit(version = nil)
    version ||= stored_version
    if options[:after] == "default" || !options[:after]
      config.run_hook_for(:before, :commit, version)
      guarded_system("git add #{DIR}")
      guarded_system("git add #{Releasetool::Util.version_file}") if File.exist?(Releasetool::Util.version_file)
      args = ["git", "commit", DIR]
      args << Releasetool::Util.version_file if File.exist?(Releasetool::Util.version_file)
      args << "-e" if options[:edit]
      args << "-m" << DEFAULT_COMMIT_MESSAGE
      guarded_system(Shellwords.join(args))
    end
    config.run_hook_for(:after, :commit, version) if options[:after]
  end

  desc "tag (NEW_VERSION)", <<-END
      Tag release.
      If no version given, it will use the version stored by release start
  END

  def tag(version = nil)
    version ||= stored_version
    last_useful_commit = guarded_capture("git log -1 HEAD^ --pretty=format:%s").strip
    guarded_system("git tag -a #{version} -e -m #{last_useful_commit.shellescape}")
  end

  desc "push (NEW_VERSION)", <<-END
      pushes current branch and tag
      If no version given, it will use the version stored by release start.
  END

  def push(version = nil)
    version ||= stored_version
    guarded_system("git push")
    guarded_system("git push origin #{version}")
    remove_stored_version
  end

  desc "abort", <<-END
      throws away the version stored by release start.
  END

  def abort
    remove_stored_version
  end

  map %w[--version -v] => :__print_version

  desc "--version, -v", "print the version"

  def __print_version
    say "Releasetool v#{Releasetool::VERSION}"
  end

  protected

  def start_release(specified_version, previous)
    raise Thor::Error, "Can't start when already started on a version. release abort or release finish" if File.exist?(RELEASE_MARKER_FILE)

    version = specified_version ? Releasetool::Version.new(specified_version) : next_version(previous)
    config.around_hooks(:start, version) do
      File.write(RELEASE_MARKER_FILE, version)
      Releasetool::Release.new(version, previous: previous).prepare(edit: options[:edit])
    end
  end

  def next_version(previous)
    if options[:major]
      previous.next_major
    elsif options[:minor]
      previous.next_minor
    else
      previous.next_patch
    end
  end

  def previous_version
    tag = options[:since] || `git describe --abbrev=0 --tags 2>/dev/null`.strip
    raise Thor::Error, "No previous tag found. Use release init VERSION for the first release." if tag.empty?

    Releasetool::Version.new(tag)
  end
end
