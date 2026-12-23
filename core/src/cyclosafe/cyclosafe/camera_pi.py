# Created on Tue Aug 05 2025
# Updated on Tue Aug 05 2025
#
#  This file is part of Cyclosafe
# Copyright (c) 2025 Nicolas Pirard @Anvently
#
# This software is governed by the CeCILL license under French law and
# abiding by the rules of distribution of free software. You can use,
# modify and/or redistribute the software under the terms of the CeCILL
# license as circulated by CEA, CNRS and INRIA at:
# https://cecill.info/licences/Licence_CeCILL-B_V1-en.html


import time
import rclpy
from rclpy.duration import Duration
from rclpy.executors import ExternalShutdownException
from rclpy.time import Time
from picamera2 import Picamera2, Preview
from libcamera import Transform
from cyclosafe.src.ACamera import AImagePublisher
from typing import Any

# An older image means that SensorTimestamp can't be trusted
MAX_IMAGE_AGE_NS = 1000 * 1000 * 1000

class ImagePublisherPy(AImagePublisher):
	def init_camera(self):
		self.cam = Picamera2()
		capture_config = self.cam.create_video_configuration(
			main={
				"size": (self.resolution[0], self.resolution[1]),
				"format": "RGB888"
			},
			transform=Transform(vflip=False, hflip=False)
		)
		self.cam.configure(capture_config)
		if self.preview:
			self.cam.start_preview(Preview.DRM)
		self.count = 0
		#self.cam.options["quality"] = self.quality
		#self.cam.options["compress_level"] = 2
		self.cam.start()

	def capture(self) -> tuple[Any, Time]:
		"""Return the image array and the time at which the sensor captured it"""
		request = self.cam.capture_request()
		try:
			image = request.make_array("main")
			sensor_ns = request.get_metadata().get("SensorTimestamp")
		finally:
			# Always give the buffer back, or the camera ends up stalling
			request.release()
		stamp = self.sensor_time_to_stamp(sensor_ns)

		# Vérification que l'image n'est pas vide
		if image is None or image.size == 0:
			self.get_logger().warn("Captured image is empty!")
			return (None, stamp)
		
		# Vérification des dimensions de l'image
		self.get_logger().debug(f"Captured image shape: {image.shape}, dtype: {image.dtype}")
		
		return (image, stamp)

	def sensor_time_to_stamp(self, sensor_ns: int | None) -> Time:
		"""Convert a SensorTimestamp to ROS time.
		It is read by the kernel from CLOCK_MONOTONIC (time since boot) when the frame starts.
		The conversion goes through the age of the image, computed again for each image, so
		that it remains right when chrony adjusts the system time."""
		now = self.get_clock().now()
		if sensor_ns is None:
			self.get_logger().warn("No SensorTimestamp, using the current time", throttle_duration_sec=10.0)
			return now
		age_ns = time.clock_gettime_ns(time.CLOCK_MONOTONIC) - sensor_ns
		if not 0 <= age_ns <= MAX_IMAGE_AGE_NS:
			self.get_logger().warn(f"Unexpected image age ({age_ns / 1e6:.1f} ms), using the current time", throttle_duration_sec=10.0)
			return now
		self.get_logger().debug(f"Image age: {age_ns / 1e6:.1f} ms")
		return now - Duration(nanoseconds=age_ns)

	def destroy(self):
		if hasattr(self, 'cam'):
			self.cam.stop()
			self.cam.close()
		super().destroy_node()

def main(args=None):
	image_publisher = None
	try:
		rclpy.init(args=args)
		image_publisher = ImagePublisherPy()
		rclpy.spin(image_publisher)
	
	except (KeyboardInterrupt, ExternalShutdownException):
		pass

	finally:
		if image_publisher is not None:
			image_publisher.destroy()
		# The context is already shut down when stopped by a signal
		rclpy.try_shutdown()

if __name__ == '__main__':
	main()

