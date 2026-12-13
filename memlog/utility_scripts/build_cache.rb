# Shared development-cache policy. Keep identical in each checkout.
require 'digest'
require 'fileutils'
require 'json'
require 'open3'
require 'securerandom'
require 'time'

class BuildCache
  LAYOUT = {
    ttr: '.local-work/hardening-n29/test-dd',
    proxy: 'build/DevelopmentDerivedData',
    cold: 'build/fastlane/DerivedData'
  }.freeze
  COMPILER = %w[Build/Intermediates.noindex CompilationCache.noindex Index.noindex
                ModuleCache.noindex SDKExplicitPrecompiledModules SDKStatCaches.noindex].freeze
  # Do not sweep DerivedData, SourcePackages, logs, release products or test evidence.
  DEBUG = ['Debug', 'Developer Tool Debug', 'Debug-iphonesimulator', 'Debug-appletvsimulator',
           'Debug-iphoneos'].map { |name| "Build/Products/#{name}" }.freeze
  PACKAGES = %w[ColdSpotPingTransport ColdSpotDNSTransport ColdSpotDNSAdvisor ColdSpotDiagnostics].freeze
  attr_reader :path

  def initialize(root, project)
    @root = File.realpath(root)
    @path = File.join(@root, LAYOUT.fetch(project))
    @state = File.join(@root, project == :ttr ? '.local-work' : 'build', '.build-cache')
    @file = File.join(@state, 'history.json')
    @slots = (COMPILER + DEBUG).map { |n| File.join(LAYOUT.fetch(project), n) }
    if project == :cold
      # Use SwiftPM's existing per-package workspace. Only its generated
      # compiler output rotates. Checkouts and dependency state stay in place.
      products = %w[Intermediates.noindex CompilationCache.noindex ModuleCache.noindex
                    SDKExplicitPrecompiledModules SDKStatCaches.noindex PCH v5 Products/Debug]
      @slots += PACKAGES.product(products).map { |pkg, sub| "Packages/#{pkg}/.build/out/#{sub}" }
    elsif project == :proxy
      @slots << 'build/DevelopmentDerivedData/Build/Products/Variant-NoSanitizers/Debug'
    end
  end

  def git(*args)
    out, err, status = Open3.capture3('git', '-C', @root, *args)
    raise "cache identity unavailable: #{err}" unless status.success?
    out.strip
  end

  def checked(path)
    raise 'outside repository' unless path.start_with?(@root + '/')
    current = @root
    path.delete_prefix(@root + '/').split('/').each do |name|
      current = File.join(current, name)
      raise "unsafe cache path: #{current}" if name == '..' || File.symlink?(current)
    end
    path
  end

  def read
    return {'version'=>1, 'runs'=>[]} unless File.exist?(checked(@file))
    data = JSON.parse(File.read(@file))
    raise 'invalid cache history' unless data['version'] == 1 && data['runs'].is_a?(Array)
    data
  end

  def save
    tmp = @file + '.' + SecureRandom.hex(8)
    File.open(tmp, 'wx', 0600) { |f| f.write(JSON.generate(@data)); f.flush; f.fsync }
    File.rename(tmp, @file)
  end

  def inventory
    @slots.each_with_object({}) do |name, entries|
      dir = checked(File.join(@root, name))
      next unless File.exist?(dir)
      st = File.lstat(dir)
      raise "invalid cache directory: #{dir}" unless st.directory? && st.uid == Process.uid
      entries[name] = [st.dev, st.ino]
    end
  end

  def prune(expected)
    present = inventory
    names = expected.keys & present.keys
    return if names.empty?
    raise 'cache identity changed' unless names.all? { |n| expected[n] == present[n] }
    dirs = names.map { |name| File.join(@root, name) }
    raise 'tracked build path' unless git('ls-files', '--', *dirs).empty?
    raise 'missing cache owner check' unless git('rev-parse', '--show-toplevel') == @root
    parents = dirs.flat_map do |dir|
      chain = []
      until dir == @root
        chain << dir
        dir = File.dirname(dir)
      end
      chain
    end
    parents.uniq.each do |d|
      raise "pinned: #{d}" if %w[.keep .artifact-owner.json .git].any? { |n| File.exist?(File.join(d,n)) }
    end
    verify_idle(dirs)
    dirs.each do |dir|
      name = dir.delete_prefix(@root + '/')
      st = File.lstat(checked(dir))
      raise 'cache replaced' unless [st.dev, st.ino] == expected[name]
      FileUtils.remove_entry_secure(dir)
    end
  end

  def verify_idle(dirs)
    files, err, status = Open3.capture3('/usr/sbin/lsof', '-nP', '-Fn', '-u', Process.uid.to_s)
    raise 'cache ownership unavailable' unless status.success? && err.empty? && !files.empty?
    processes, _, status = Open3.capture3('/bin/ps', '-axo', 'command=')
    raise 'process inspection unavailable' unless status.success?
    [path, *dirs.map { |d| File.dirname(d) }].uniq.each do |base|
      running = processes.lines.any? do |line|
        line.include?(base) && line.match?(/xcodebuild|swift-build|swift-test|swift-frontend|xctest/)
      end
      raise 'cache busy' if running || files.include?(base + '/')
    end
  end

  def toolchain
    out, _, status = Open3.capture3('/usr/bin/xcodebuild','-version')
    status.success? ? out : nil
  end

  def snapshot
    branch = git('rev-parse','--abbrev-ref','HEAD')
    rev = git('rev-parse','HEAD')
    [branch == 'HEAD' ? "detached/#{rev}" : branch, rev,
     git('status','--porcelain','--untracked-files=normal').empty?]
  end

  def run(label, scheduled: ENV['BUILD_CACHE_SCHEDULED'] == '1' || ENV['GITHUB_EVENT_NAME'] == 'schedule')
    raise 'wrong cache root' unless git('rev-parse', '--show-toplevel') == @root
    FileUtils.mkdir_p(checked(@state))
    File.open(checked(File.join(@state,'lock')), File::RDWR|File::CREAT, 0600) do |lock|
      raise 'build cache busy' unless lock.flock(File::LOCK_EX|File::LOCK_NB)
      @data = read
      branch, rev, clean = snapshot
      transient = scheduled || File.file?(File.join(@root,'.git')) || branch.start_with?('detached/')
      if @data['temporary']
        # On restart, only recover identities actually journaled by this lane.
        known = @data.fetch('owned')
        raise 'unverified interrupted cache output' unless (inventory.keys - known.keys).empty?
        prune(known.reject { |name,_| @data['temporary'].include?(name) })
        @data.delete('temporary')
        save
      end
      # A scheduled job borrows the developer slot. It never invalidates
      # pre-existing trees or moves the developer's branch baseline.
      switched = !scheduled && @data['branch'] && @data['branch'] != branch
      if switched
        raise 'unregistered cache output' unless (inventory.keys - @data.fetch('owned').keys).empty?
        prune(@data.fetch('owned'))
        raise 'unregistered cache output' unless inventory.empty?
      end
      previous_slots = @data['owned']
      initial = inventory
      kind = if switched
               'switch'
             elsif initial.empty?
               'cold'
             else
               @data['branch'] ? 'reuse' : 'adopt'
             end
      @data['branch'] = branch unless scheduled && @data['branch']
      @data['owned'] = initial
      @data['temporary'] = initial.keys if transient
      save
      version = toolchain
      key = Digest::SHA256.hexdigest([label, branch, rev, version, ENV['DEVELOPER_DIR'], RUBY_PLATFORM].join("\0"))
      row = {'utc'=>Time.now.utc.iso8601, 'branch'=>branch, 'revision'=>rev,
             'lane'=>label, 'kind'=>kind, 'temporary'=>transient, 'key'=>key, 'success'=>false}
      @seconds = nil
      start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      begin
        result = yield self
        row['success'] = true
        result
      ensure
        row['elapsed_s'] = (Process.clock_gettime(Process::CLOCK_MONOTONIC)-start).round(3)
        row['build_s'] = @seconds.round(3) if @seconds
        row['comparable'] = !!(clean && version && !transient && row['success'] && snapshot == [branch,rev,true])
        prior = @data['runs'].last
        if row['comparable'] && kind == 'reuse' && initial == previous_slots && prior && prior['kind'] == 'switch' &&
           prior['comparable'] && prior['key'] == key && prior['build_s'] && row['build_s']
          row['switch_penalty_s'] = (prior['build_s'] - row['build_s']).round(3)
        end
        @data['runs'] = (@data['runs'] + [row]).last(100)
        @data['owned'] = inventory
        save
        if transient
          prune(@data['owned'].reject { |n,_| initial.key?(n) })
          @data.delete('temporary')
          @data['owned'] = inventory
          save
        end
      end
    end
  end

  def build_seconds(seconds)
    @seconds = Float(seconds)
  end

  def measure
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    result = yield
    build_seconds(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)
    result
  end
end

if $PROGRAM_NAME == __FILE__
  project = ARGV.shift.to_s.to_sym
  root = File.expand_path(project == :cold ? '..' : '../..', __dir__)
  cache = BuildCache.new(root, project)
  action = ARGV.shift
  if action == 'report'
    state = cache.read
    runs = state.fetch('runs')
    pairs = runs.map { |r| r['switch_penalty_s'] }.compact.sort
    median = pairs.empty? ? nil : (pairs[(pairs.size-1)/2]+pairs[pairs.size/2])/2.0
    puts JSON.pretty_generate(cleanup_pending: state.key?('temporary'), samples: runs.size, matched: pairs.size, median_switch_penalty_s: median, recent: runs.last(8))
  elsif action == 'proxy-test' && project == :proxy
    lane = ARGV.shift
    script = {'focused'=>'focused_test.sh','host'=>'host_ui_test.sh'}.fetch(lane)
    code = 0
    begin
      cache.run("#{lane}-#{Digest::SHA256.hexdigest(ARGV.to_json)[0,12]}") do
        marker = File.join(root,'build','.build-cache',SecureRandom.hex(12))
        begin
          success = system({'PROXY_CACHE_OWNER'=>Process.pid.to_s,'PROXY_CACHE_SECONDS'=>marker},
                           '/bin/zsh', File.join(__dir__,script), *ARGV)
          code = $?.exitstatus || 125
          cache.build_seconds(File.read(marker)) if File.file?(marker) && !File.symlink?(marker)
          raise 'test command failed' unless success
        ensure
          File.unlink(marker) if File.file?(marker)
        end
      end
    rescue StandardError => e
      warn e.message
      exit(code.zero? ? 75 : code)
    end
  else
    abort 'Expected ttr, proxy or cold followed by report'
  end
end
