# Created on Tue Aug 05 2025
# Updated on Wed Dec 23 2026
#
#  This file is part of Cyclosafe
# Copyright (c) 2025 Nicolas Pirard @Anvently
#
# This software is governed by the CeCILL license under French law and
# abiding by the rules of distribution of free software. You can use,
# modify and/or redistribute the software under the terms of the CeCILL
# license as circulated by CEA, CNRS and INRIA at:
# https://cecill.info/licences/Licence_CeCILL-B_V1-en.html

import threading, time
from datetime import datetime
import rclpy
from rclpy.node import Node
from rclpy.executors import ExternalShutdownException
from rcl_interfaces.msg import ParameterDescriptor
from gps_msgs.msg import GPSFix, GPSStatus
import gps, gps.client

"""
The GPS serial port is read exclusively by gpsd (which also provides the time to chrony).
This node is a gpsd client: it reads the TPV (position, speed) and SKY (satellites, DOP) JSON reports.
A message is published each time a TPV is received.

TPV.mode: 0 = unknown, 1 = no fix, 2 = 2D fix, 3 = 3D fix
GPSFix: NaN = unknown, except for the DOP and the GPS time (0 = unknown)
"""

RETRY_PERIOD = 10.0

class GPSPublisher(Node):

	def __init__(self):
		super().__init__('gps')
		self.declare_parameter('host', '127.0.0.1', ParameterDescriptor(description="gpsd host"))
		self.declare_parameter('gpsd_port', '2947', ParameterDescriptor(description="gpsd port"))
		self.declare_parameter('start_time', 0.0, ParameterDescriptor(description="Time to be used as the beginning of the simulation. Float value of seconds since epoch."))
		self.host = self.get_parameter('host').get_parameter_value().string_value
		self.gpsd_port = self.get_parameter('gpsd_port').get_parameter_value().string_value

		self.reset()
		self.pub = self.create_publisher(GPSFix, 'gps', 10)
		threading.Thread(target=self.read_loop, daemon=True).start()

	def reset(self):
		"""Forget the satellites, received separately from the position"""
		self.sky = GPSStatus()
		self.hdop = 0.0
		self.pdop = 0.0

	def read_loop(self):
		"""Runs in its own thread: blocks until gpsd sends a report. Nothing is published
		while the GPS is silent."""
		while rclpy.ok():
			session = None
			try:
				session = gps.gps(host=self.host, port=self.gpsd_port, mode=gps.WATCH_ENABLE | gps.WATCH_JSON)
				self.get_logger().info(f"connected to gpsd on {self.host}:{self.gpsd_port}")
				self.reset()
				while self.read_report(session):
					pass
				raise ConnectionError("connection to gpsd lost")

			except Exception as e:
				# The node is being stopped
				if not rclpy.ok():
					return
				self.get_logger().error(f"Failed to read from gpsd: {e!r}\nRetrying...")
			finally:
				if session:
					session.close()
			time.sleep(RETRY_PERIOD)

	def read_report(self, session) -> bool:
		"""Wait for a report and handle it. Return False if the connection is lost."""
		try:
			if session.read() != 0:
				return False
		except gps.client.json_error as e:
			# Does not inherit from Exception: would silently end the thread
			self.get_logger().warn(f"Invalid report from gpsd ignored: {e.explanation}")
			return True
		# Empty after a partial read: session.data still holds the previous report
		if session.response:
			try:
				self.parse(session.data)
			except Exception as e:
				# The node is being stopped: publishing is not possible anymore
				if not rclpy.ok():
					raise
				# The connection is still fine: only this report is lost
				self.get_logger().warn(f"Unexpected report from gpsd ignored: {e!r}", throttle_duration_sec=10.0)
		return True

	def parse(self, report):
		report_class = report.get('class')
		if report_class == 'TPV':
			self.publish(report)
		elif report_class == 'SKY':
			self.parse_sky(report)

	def parse_sky(self, report):
		# gpsd may send partial SKY reports: only update the fields present
		self.hdop = report.get('hdop', self.hdop)
		self.pdop = report.get('pdop', self.pdop)
		satellites = report.get('satellites')
		if satellites is not None:
			used = [sat for sat in satellites if sat.get('used')]
			self.sky = GPSStatus(
				satellites_used = len(used),
				satellite_used_prn = [sat['PRN'] for sat in used],
				satellites_visible = len(satellites),
				satellite_visible_prn = [sat['PRN'] for sat in satellites],
				satellite_visible_z = [round(sat.get('el', 0)) for sat in satellites],
				satellite_visible_azimuth = [round(sat.get('az', 0)) for sat in satellites],
				satellite_visible_snr = [round(sat.get('ss', 0)) for sat in satellites],
			)
		elif 'uSat' in report:
			self.sky.satellites_used = report['uSat']

	def publish(self, report):
		nan = float('NaN')
		msg = GPSFix(status = self.sky, hdop = self.hdop, pdop = self.pdop)
		msg.header.stamp = self.get_clock().now().to_msg()
		msg.header.frame_id = 'gps'
		msg.status.header = msg.header
		if report.get('mode', 0) >= 2:
			msg.status.status = GPSStatus.STATUS_FIX
			fix = report
		else:
			# Do not use the values sent without a fix
			msg.status.status = GPSStatus.STATUS_NO_FIX
			fix = {}
		msg.latitude = fix.get('lat', nan)
		msg.longitude = fix.get('lon', nan)
		# Height above the WGS84 ellipsoid, like the ROS 2 gpsd_client. No fallback
		# on altMSL/alt: it would mix two references
		msg.altitude = fix.get('altHAE', nan)
		msg.speed = fix.get('speed', nan)
		msg.track = fix.get('track', nan)
		msg.climb = fix.get('climb', nan)
		msg.err_horz = fix.get('eph', nan)
		msg.err_vert = fix.get('epv', nan)
		msg.err_speed = fix.get('eps', nan)
		# Compared to header.stamp, makes it possible to correct the clock of a record which
		# started before the time synchronisation
		if fix.get('time'):
			msg.time = datetime.fromisoformat(fix.get('time')).timestamp()
		self.get_logger().debug(
			f"lat={msg.latitude}, lon={msg.longitude}, alt={msg.altitude}, speed={msg.speed}, "
			f"used={msg.status.satellites_used}, hdop={msg.hdop}, pdop={msg.pdop}")
		self.pub.publish(msg)


def main(args=None):
	try:
		rclpy.init(args=args)
		sensor_publisher = GPSPublisher()
		rclpy.spin(sensor_publisher)

	except (KeyboardInterrupt, ExternalShutdownException):
		pass


if __name__ == '__main__':
	main()
