def claude_limits
  args = %w[-p --input-format stream-json --output-format stream-json --verbose --no-session-persistence --strict-mcp-config]
  args += ['--setting-sources', 'user', '--settings', '{"disableAllHooks":true}', '--tools', '']
  exchange('claude', args) do |input, output|
    input.puts JSON.generate(type: 'control_request', request_id: 'quota', request: {subtype: 'get_usage', skip_behaviors: true})
    reply = receive(output) { |m| m['type'] == 'control_response' && m.dig('response', 'request_id') == 'quota' }
    limits = reply.dig('response', 'response', 'rate_limits') || {}
    fable = Array(limits['model_scoped']).find { |row| row['display_name'].to_s.casecmp('Fable').zero? }
    windows = {}
    {'5h' => limits['five_hour'], '7d' => limits['seven_day'], 'Fable' => fable}.each do |label, window|
      next unless window && window['utilization'].is_a?(Numeric)
      reset = window['resets_at']
      windows[label] = {used: window['utilization'], reset: reset && Time.iso8601(reset).to_i * 1000}
    end
    windows
  end
end

require 'digest'
require 'net/http'

# Use the same per-profile login item as Claude Code. Only this subprocess
# handles the credential. The host sees the final quota measurements.
def claude_login
  profile = ENV.fetch('CLAUDE_SECURESTORAGE_CONFIG_DIR') { ENV['CLAUDE_CONFIG_DIR'] }
  suffix = profile.to_s.empty? ? '' : '-' + Digest::SHA256.hexdigest(profile.unicode_normalize(:nfc))[0, 8]
  require 'etc'
  raw, status = Open3.capture2('/usr/bin/security', 'find-generic-password',
    '-a', Etc.getpwuid.name, '-s', "Claude Code-credentials#{suffix}", '-w', err: File::NULL)
  if status.success?
    raw = [raw.strip].pack('H*') if raw.strip.match?(/\A(?:[0-9a-fA-F]{2})+\z/)
    login = JSON.parse(raw)['claudeAiOauth']
    return login if login && !login['accessToken'].to_s.empty?
  end
  dir = profile.to_s.empty? ? File.expand_path('~/.claude') : profile
  file = File.join(dir, '.credentials.json')
  JSON.parse(File.binread(file))['claudeAiOauth'] if File.file?(file)
end

def add_window(windows, label, used, reset)
  return unless used.is_a?(Numeric) && (0..100).cover?(used)
  millis = case reset
           when String then Time.iso8601(reset).to_i * 1000
           when Numeric then reset > 1e12 ? reset.to_i : reset.to_i * 1000
           end
  windows[label] = {used: used, reset: millis}
end

def reported_windows(data)
  windows = {}
  {'five_hour' => '5h', 'seven_day' => '7d', 'fable_weekly' => 'Fable',
   'fable_seven_day' => 'Fable', 'seven_day_fable' => 'Fable'}.each do |key, label|
    row = data[key]
    add_window(windows, label, row['utilization'] || row['used_percentage'], row['resets_at']) if row.is_a?(Hash)
  end
  Array(data['model_scoped']).each do |row|
    next unless row.is_a?(Hash) && row['display_name'].to_s.strip.casecmp('Fable').zero?
    add_window(windows, 'Fable', row['utilization'], row['resets_at'])
  end
  Array(data['limits']).each do |row|
    next unless row.is_a?(Hash)
    label = case row['kind']
            when 'session' then '5h'
            when 'weekly_all' then '7d'
            when 'weekly_scoped' then 'Fable' if row.dig('scope', 'model', 'display_name').to_s.strip.casecmp('Fable').zero?
            end
    add_window(windows, label, row['percent'], row['resets_at']) if label
  end
  windows
end

def account_cache
  root = ENV['CLAUDE_CONFIG_DIR']
  path = root.to_s.empty? ? File.expand_path('~/.claude.json') : File.join(root, '.claude.json')
  return unless File.file?(path)
  config = JSON.parse(File.read(path))
  cached = config['cachedUsageUtilization']
  owner = config.dig('oauthAccount', 'accountUuid')
  return unless owner && cached && cached['accountUuid'] == owner && cached['fetchedAtMs'].is_a?(Numeric)
  windows = reported_windows(cached['utilization'] || {})
  {windows: windows, observed: cached['fetchedAtMs']} unless windows.empty?
rescue IOError, SystemCallError, JSON::ParserError
  nil
end

def claude_reading
  login = claude_login
  token = login && login['accessToken']
  return {active: false} if login && login['subscriptionType'].to_s.downcase == 'free'
  if token && !token.empty?
    uri = URI('https://api.anthropic.com/api/oauth/usage')
    request = Net::HTTP::Get.new(uri)
    request['Authorization'] = 'Bearer ' + token
    request['anthropic-beta'] = 'oauth-2025-04-20'
    request['User-Agent'] = 'Alas-Agent-Quotas/2.0'
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10) { |http| http.request(request) }
    if response.code == '200'
      windows = reported_windows(JSON.parse(response.body))
      return {windows: windows, observed: Time.now.to_i * 1000} unless windows.empty?
      return {active: false}
    elsif %w[401 403].include?(response.code)
      return {active: false}
    elsif response.code == '429'
      retry_after = response['Retry-After'].to_s
      delay = Integer(retry_after, exception: false)
      unless delay
        retry_date = Time.httpdate(retry_after) rescue nil
        delay = retry_date ? retry_date.to_i - Time.now.to_i : 300
      end
      return (account_cache || {error: 'Anthropic temporarily limited usage checks.'}).merge(retryAt: (Time.now.to_i + [delay, 60].max) * 1000)
    end
  end
  unless token && !token.empty?
    # A previous account's cache can survive logout. Only a current CLI
    # subscription can supply a headless reading without a local OAuth token.
    auth = exchange('claude', %w[auth status --json]) { |_input, output| JSON.parse(output.read) }
    return {active: false} unless auth['loggedIn'] && auth['authMethod'] == 'claude.ai' &&
      ![nil, '', 'free'].include?(auth['subscriptionType'])
  end
  cached = account_cache if token && !token.empty?
  return cached if cached && (Time.now.to_i * 1000 - cached[:observed]).between?(0, 300_000)
  windows = claude_limits rescue {}
  return {windows: windows, observed: Time.now.to_i * 1000} unless windows.empty?
  cached || {error: 'Claude usage is unavailable. Check the active Claude Code login.'}
end

if $PROGRAM_NAME == __FILE__
  begin
    puts JSON.generate(claude_reading)
  rescue Errno::ENOENT
    puts JSON.generate(active: false)
  rescue StandardError
    puts JSON.generate(error: 'Could not read Claude usage. Check the connection and Claude Code login.')
  end
end
